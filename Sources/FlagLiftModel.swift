import Foundation
import Combine

enum FlagLiftError: LocalizedError {
    case badFileName
    case noDocument
    case backupForOtherFile(backup: String, target: String)
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case .badFileName:
            return "Plist filename must be non-empty, contain no '/' or '..', and end in .plist."
        case .noDocument:
            return "No plist is loaded. Tap Read, create a new plist, or import a local plist first."
        case let .backupForOtherFile(backup, target):
            return "Backup \(backup) does not belong to \(target). Set the filename to match before loading it."
        case let .verificationFailed(detail):
            return "Write verification failed: read-back bytes differ from the written plist. \(detail)"
        }
    }
}

/// Owns the remote FeatureFlags session: tunnel status, read/write via AirliftFFI,
/// local document edits, backups and rollback verification.
final class FlagLiftModel: ObservableObject {
    static let remoteDirectory = "/var/preferences/FeatureFlags"
    static let candidateFileNames = ["Settings.plist", "Global.plist"]

    @Published var pairingAvailable = false
    @Published var fileName = "Settings.plist"
    @Published private(set) var loadedFileName: String?
    @Published var document: FlagDocument?
    @Published private(set) var lastRemoteData: Data?
    @Published private(set) var loadedAt: Date?

    @Published private(set) var isLoading = false
    @Published private(set) var isWriting = false
    @Published private(set) var isTesting = false
    @Published private(set) var readChannelWorks = false

    @Published var statusText = "No flags loaded."
    @Published var errorText: String?

    @Published var backups: [BackupItem] = []

    @Published var targetHost: String = "10.7.0.1" {
        didSet {
            UserDefaults.standard.set(targetHost, forKey: "FlagLift.targetHost")
        }
    }
    @Published private(set) var vpnUp = false
    @Published private(set) var wifiUp = false
    @Published private(set) var networkDetail = ""

    private let targetHostDefaultsKey = "FlagLift.targetHost"

    init() {
        let saved = UserDefaults.standard.string(forKey: targetHostDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        targetHost = saved.isEmpty ? "10.7.0.1" : saved
        refreshPairingState()
        refreshNetwork()
        refreshBackups()
    }

    // MARK: - Pairing / tunnel state

    func refreshPairingState() {
        let path = PairingController.pairingFilePath()
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        pairingAvailable = size > 0
    }

    func refreshNetwork() {
        let host = targetHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = NetworkStatus.summarize(deviceIP: host.isEmpty ? "10.7.0.1" : host)
        vpnUp = summary.vpn
        wifiUp = summary.wifi
        networkDetail = summary.detail

        var candidates: [String] = []
        if !host.isEmpty {
            candidates.append(host)
        }
        for candidate in NetworkStatus.tunnelHostCandidates() where !candidates.contains(candidate) {
            candidates.append(candidate)
        }
        AirliftClient.shared.configureHosts(primary: host.isEmpty ? nil : host, extra: candidates)
    }

    private func requirePairingPath() throws -> String {
        let path = PairingController.pairingFilePath()
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0 else { throw AirliftError.noPairingFile }
        return path
    }

    private func normalizedFileName() throws -> String {
        var name = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains("..") else {
            throw FlagLiftError.badFileName
        }
        if !name.lowercased().hasSuffix(".plist") {
            name += ".plist"
        }
        return name
    }

    private func remotePath(for name: String) -> String {
        "\(Self.remoteDirectory)/\(name)"
    }

    // MARK: - Read / write / canary / respring

    func readFlags() {
        guard !isLoading, !isWriting else { return }

        do {
            let requestedName = try normalizedFileName()
            if fileName != requestedName { fileName = requestedName }
            let pairingPath = try requirePairingPath()
            refreshNetwork()

            var names = [requestedName]
            if requestedName == "Global.plist" {
                names.append("Settings.plist")
            } else if requestedName == "Settings.plist" {
                names.append("Global.plist")
            }
            let targets = names.map { (name: $0, path: remotePath(for: $0)) }

            errorText = nil
            isLoading = true
            statusText = "Reading \(targets[0].path)…"
            LogCenter.shared.append("[FlagLift] reading \(targets[0].path)")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var attempts: [(name: String, path: String, error: String)] = []

                for target in targets {
                    if target.path != targets[0].path {
                        DispatchQueue.main.async {
                            self?.statusText = "\(targets[0].name) failed; trying \(target.name)…"
                        }
                        LogCenter.shared.append("[FlagLift] trying fallback \(target.path)")
                    }

                    do {
                        let data = try AirliftClient.shared.readFile(
                            pairingPath: pairingPath,
                            iosPath: target.path,
                            log: nil
                        )
                        let parsed = try FlagDocument(data: data)

                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.isLoading = false
                            self.fileName = target.name
                            self.document = parsed
                            self.loadedFileName = target.name
                            self.lastRemoteData = data
                            self.loadedAt = Date()
                            self.readChannelWorks = true
                            let fallbackNote = target.name == requestedName ? "" : " (fallback from \(requestedName))"
                            self.statusText = "Loaded \(target.path)\(fallbackNote) — \(parsed.domainCount) domains, \(parsed.totalKeyCount) keys (\(data.count) bytes)"
                            self.errorText = nil
                            try? BackupStore.shared.saveOriginalIfNeeded(data: data, filename: target.name)
                            self.refreshBackups()
                            LogCenter.shared.append("[FlagLift] read \(target.path): \(data.count) bytes, \(parsed.totalKeyCount) keys")
                        }
                        return
                    } catch {
                        let message = error.localizedDescription
                        attempts.append((target.name, target.path, message))
                        LogCenter.shared.append("[FlagLift] read \(target.path) failed: \(message)")
                    }
                }

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isLoading = false
                    self.readChannelWorks = false
                    self.statusText = "Read failed for all candidate plists."
                    let names = attempts.map { $0.name }.joined(separator: " or ")
                    let details = attempts.map { "\($0.name): \($0.error)" }.joined(separator: "\n")
                    self.errorText = """
                    Could not read \(names) from \(Self.remoteDirectory).
                    \(details)

                    AirTraffic read is a move-out / read-back / restore cycle. It fails if the plist does not exist (\(Self.candidateFileNames.joined(separator: " / ")) are the known names), if AirTraffic cannot remove it from that directory, or if the read-back channel itself fails. A moved copy may remain in /var/mobile/Media as airlift-recovered-*.

                    Workaround: create a local plist with New empty plist or Import local plist, edit it, then Write it. The write channel is independent of the read channel; read-back verification degrades to a warning when the read channel is unavailable.
                    """
                }
            }
        } catch {
            errorText = error.localizedDescription
            statusText = "Read not started."
        }
    }

    func writeFlags() {
        guard !isLoading, !isWriting else { return }

        do {
            let name = try normalizedFileName()
            if fileName != name { fileName = name }
            guard let currentDocument = document else { throw FlagLiftError.noDocument }
            let pairingPath = try requirePairingPath()
            let data = try currentDocument.serializedData()
            let remotePath = remotePath(for: name)
            let previous = lastRemoteData
            let verifyReadback = readChannelWorks
            refreshNetwork()

            errorText = nil
            isWriting = true
            statusText = "Writing \(remotePath)…"
            LogCenter.shared.append("[FlagLift] writing \(remotePath) (\(data.count) bytes)")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let fm = FileManager.default
                let stage = fm.temporaryDirectory.appendingPathComponent("flaglift-write-\(UUID().uuidString)", isDirectory: true)

                do {
                    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: stage) }

                    try data.write(to: stage.appendingPathComponent(name), options: .atomic)

                    if let previous {
                        _ = try? BackupStore.shared.save(data: previous, filename: name, label: "pre-write")
                    }

                    try AirliftClient.shared.writeDirectory(
                        pairingPath: pairingPath,
                        sourceDir: stage.path,
                        targetDir: Self.remoteDirectory,
                        log: nil
                    )

                    var verificationWarning: String?
                    var readbackFailed = false

                    if !verifyReadback {
                        // Reading moves the target out and restores it; never run a speculative read-back
                        // when this session has not already proven that the read channel works here.
                        verificationWarning = "read-back skipped because the AirTraffic read channel is not proven on this device"
                    } else {
                        do {
                            let readBack = try AirliftClient.shared.readFile(
                                pairingPath: pairingPath,
                                iosPath: remotePath,
                                log: nil
                            )

                            guard readBack == data else {
                                var rollbackMessage = "no previous remote data available for rollback"
                                if let previous {
                                    let rollbackDir = fm.temporaryDirectory.appendingPathComponent("flaglift-rollback-\(UUID().uuidString)", isDirectory: true)
                                    try? fm.createDirectory(at: rollbackDir, withIntermediateDirectories: true)
                                    defer { try? fm.removeItem(at: rollbackDir) }
                                    do {
                                        try previous.write(to: rollbackDir.appendingPathComponent(name), options: .atomic)
                                        try AirliftClient.shared.writeDirectory(
                                            pairingPath: pairingPath,
                                            sourceDir: rollbackDir.path,
                                            targetDir: Self.remoteDirectory,
                                            log: nil
                                        )
                                        rollbackMessage = "rolled back to previous remote contents"
                                    } catch {
                                        rollbackMessage = "rollback failed: \(error.localizedDescription)"
                                    }
                                }
                                throw FlagLiftError.verificationFailed(rollbackMessage)
                            }
                        } catch let verifyError as FlagLiftError {
                            throw verifyError
                        } catch {
                            // The write channel succeeded; the AirTraffic read channel is unreliable on some builds.
                            verificationWarning = error.localizedDescription
                            readbackFailed = true
                        }
                    }

                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isWriting = false
                        self.loadedFileName = name
                        self.lastRemoteData = data
                        self.loadedAt = Date()
                        self.errorText = nil
                        if readbackFailed { self.readChannelWorks = false }
                        self.refreshBackups()
                        if let verificationWarning {
                            self.statusText = "Write reported success for \(remotePath) (\(data.count) bytes); \(verificationWarning). Respring, then check the flag effect."
                            LogCenter.shared.append("[FlagLift] write submitted for \(remotePath) without read-back verification: \(verificationWarning)")
                        } else {
                            self.statusText = "Wrote and verified \(remotePath) (\(data.count) bytes). Respring or reboot to apply."
                            LogCenter.shared.append("[FlagLift] write verified for \(remotePath)")
                        }
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isWriting = false
                        self.statusText = "Write failed."
                        self.errorText = error.localizedDescription
                        self.refreshBackups()
                        LogCenter.shared.append("[FlagLift] write failed: \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            errorText = error.localizedDescription
            statusText = "Write not started."
        }
    }

    func runCanary() {
        guard !isLoading, !isWriting, !isTesting else { return }

        do {
            let pairingPath = try requirePairingPath()
            let target = Self.remoteDirectory
            refreshNetwork()

            errorText = nil
            isTesting = true
            statusText = "Running canary in \(target)…"
            LogCenter.shared.append("[FlagLift] canary test in \(target)")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    let json = try AirliftClient.shared.runCanary(
                        pairingPath: pairingPath,
                        targetDirectory: target,
                        log: nil
                    )

                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isTesting = false
                        self.statusText = "Canary OK in \(target)"
                        self.errorText = nil
                        LogCenter.shared.append("[FlagLift] canary result: \(json)")
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.isTesting = false
                        self.statusText = "Canary failed. The canary also needs the move-out read-back channel; a read-channel failure here does not prove the write channel failed."
                        self.errorText = error.localizedDescription
                        LogCenter.shared.append("[FlagLift] canary failed: \(error.localizedDescription)")
                    }
                }
            }
        } catch {
            errorText = error.localizedDescription
            statusText = "Canary not started."
        }
    }

    func respring() {
        guard !isLoading, !isWriting, !isTesting else { return }

        do {
            let pairingPath = try requirePairingPath()
            refreshNetwork()

            errorText = nil
            statusText = "Requesting respring…"
            LogCenter.shared.append("[FlagLift] requesting respring")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try AirliftClient.shared.respring(pairingPath: pairingPath, log: nil)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.statusText = "Respring requested. If SpringBoard did not reload, respring manually."
                        self.errorText = nil
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.statusText = "Respring failed."
                        self.errorText = error.localizedDescription
                    }
                }
            }
        } catch {
            errorText = error.localizedDescription
            statusText = "Respring not started."
        }
    }

    // MARK: - Local document creation / import

    func newDocument() {
        do {
            let name = try normalizedFileName()
            if fileName != name { fileName = name }
            document = FlagDocument()
            loadedFileName = name
            errorText = nil
            statusText = "Created empty plist for \(name) in memory. Add flags or edit raw XML, then Write."
            LogCenter.shared.append("[FlagLift] created empty document for \(name)")
        } catch {
            errorText = error.localizedDescription
            statusText = "Could not create a document."
        }
    }

    func importLocalFile(url: URL) throws {
        let name = try normalizedFileName()
        if fileName != name { fileName = name }
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        let parsed = try FlagDocument(data: data)
        document = parsed
        loadedFileName = name
        errorText = nil
        statusText = "Imported \(url.lastPathComponent) (\(data.count) bytes) in memory for \(name). Press Write to send it."
    }

    // MARK: - In-memory edits

    func setEnabled(row: FlagRow, enabled: Bool) {
        guard var current = document else { return }
        current.setEnabled(enabled, for: row)
        document = current
        errorText = nil
        statusText = "Edited \(row.domain)/\(row.key) in memory. Press Write to send it."
    }

    func addFlag(domain: String, key: String, kind: FlagValueKind, value: String) throws {
        guard var current = document else { throw FlagLiftError.noDocument }
        try current.upsert(domain: domain, key: key, kind: kind, valueText: value)
        document = current
        errorText = nil
        statusText = "Added \(domain.trimmingCharacters(in: .whitespacesAndNewlines))/\(key.trimmingCharacters(in: .whitespacesAndNewlines)) in memory. Press Write to send it."
    }

    func applyXML(_ xml: String) throws {
        var updated = try FlagDocument(xml: xml)
        if let current = document {
            switch current.preferredFormat {
            case .binary:
                updated.preferredFormat = .binary
            default:
                updated.preferredFormat = .xml
            }
        }
        document = updated
        errorText = nil
        statusText = "Raw XML applied in memory. Press Write to send it."
    }

    // MARK: - Backups

    func refreshBackups() {
        backups = BackupStore.shared.list()
    }

    func loadBackup(_ item: BackupItem) throws {
        let name = try normalizedFileName()
        guard item.name.hasPrefix(name + "-") else {
            throw FlagLiftError.backupForOtherFile(backup: item.name, target: name)
        }
        let data = try BackupStore.shared.load(item)
        let parsed = try FlagDocument(data: data)
        document = parsed
        loadedFileName = name
        errorText = nil
        statusText = "Loaded backup \(item.name) in memory for \(name). Press Write to apply."
    }

    func deleteBackup(_ item: BackupItem) {
        try? BackupStore.shared.delete(item)
        refreshBackups()
    }
}
