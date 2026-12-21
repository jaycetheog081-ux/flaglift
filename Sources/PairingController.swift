import Foundation
import Combine

/// Drives the RPPairing host: requests Local Network permission, advertises the
/// service over Bonjour, runs `al_pairing_run_host` off the main thread, and
/// stores the resulting pairing file in Documents/flaglift_pairing.plist.
final class PairingController: ObservableObject {
    enum PairingError: LocalizedError {
        case emptyFile
        case invalidFile
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .emptyFile:
                return "The pairing file is empty."
            case .invalidFile:
                return "That file is not a valid pairing plist (no Lockdown or RemotePairing identity keys found)."
            case let .failed(message):
                return message
            }
        }
    }

    @Published private(set) var running = false
    @Published var statusText = "No pairing file"
    @Published var pairingPIN: String?
    @Published private(set) var hasPairingFile = false
    @Published private(set) var pairingFileSize = 0
    @Published private(set) var pairedDeviceName: String?

    private let hostName = "FlagLift"
    private let hostModel = "Mac17,7"
    private let bindAddress = "0.0.0.0"

    private var netService: NetService?
    private let localNetwork = LocalNetworkAuthorization()
    private let keepAlive = KeepAlive()
    private var attemptID = UUID()

    private static let altIRKKey = "FlagLift.pairingHostAltIRK"
    private static let deviceNameKey = "FlagLift.pairedDeviceName"

    // MARK: - Pairing file paths

    static var pairingFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("flaglift_pairing.plist")
    }

    static func pairingFilePath() -> String {
        pairingFileURL.path
    }

    static func syncCanonicalPairingFile(from sourcePath: String) -> String {
        let destination = pairingFileURL
        guard sourcePath != destination.path else { return destination.path }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: sourcePath)), !data.isEmpty {
            try? data.write(to: destination, options: .atomic)
        }
        return destination.path
    }

    init() {
        pairedDeviceName = UserDefaults.standard.string(forKey: Self.deviceNameKey)
        refresh()
        if hasPairingFile {
            statusText = "Pairing file ready"
        }
    }

    // MARK: - File state

    func refresh() {
        let path = Self.pairingFileURL.path
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        pairingFileSize = size
        hasPairingFile = size > 0
        if hasPairingFile {
            pairedDeviceName = UserDefaults.standard.string(forKey: Self.deviceNameKey)
        }
    }

    func importPairing(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let data = try Data(contentsOf: url)
        try installPairing(data: data, sourceName: url.lastPathComponent)
    }

    private func installPairing(data: Data, sourceName: String) throws {
        guard !data.isEmpty else { throw PairingError.emptyFile }

        var format = PropertyListSerialization.PropertyListFormat.xml
        let parsed: Any
        do {
            parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        } catch {
            throw PairingError.invalidFile
        }
        guard let plist = parsed as? [String: Any] else {
            throw PairingError.invalidFile
        }

        let keys = Set(plist.keys.map { $0.lowercased() })
        let identityKeys: Set<String> = [
            "public_key", "private_key", "identifier", "alt_irk", "remote_unlock_host_key",
            "host_certificate", "host_private_key", "root_certificate", "host_id", "udid",
            "hostcertificate", "hostprivatekey", "rootcertificate", "devicecertificate",
            "hostid", "systembuid", "uniquedeviceid"
        ]
        guard !keys.isDisjoint(with: identityKeys) else {
            throw PairingError.invalidFile
        }

        try data.write(to: Self.pairingFileURL, options: .atomic)
        refresh()
        statusText = "Imported \(sourceName) (\(data.count) B)"
        LogCenter.shared.append("[FlagLift] imported pairing file \(sourceName) (\(data.count) bytes)")
    }

    func deletePairingFile() {
        try? FileManager.default.removeItem(at: Self.pairingFileURL)
        UserDefaults.standard.removeObject(forKey: Self.altIRKKey)
        UserDefaults.standard.removeObject(forKey: Self.deviceNameKey)
        pairedDeviceName = nil
        refresh()
        statusText = "Deleted pairing file"
    }

    // MARK: - In-app pairing host

    func startPairing() {
        guard !running else { return }
        attemptID = UUID()
        running = true
        pairingPIN = nil
        stopAdvertising()
        statusText = "Requesting Local Network permission…"

        let currentAttempt = attemptID
        Task {
            _ = await self.localNetwork.request()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.running, self.attemptID == currentAttempt else { return }
                self.keepAlive.startAudio()
                self.statusText = "Broadcasting pairing host…"
                self.runHost(attemptID: currentAttempt)
            }
        }
    }

    func cancelPairing() {
        attemptID = UUID()
        stopAdvertising()
        keepAlive.stopAll()
        running = false
        pairingPIN = nil
        statusText = "Pairing cancelled"
    }

    private func runHost(attemptID: UUID) {
        let bind = bindAddress
        let name = hostName
        let model = hostModel
        let outPath = Self.pairingFileURL.path
        let altIRK = UserDefaults.standard.string(forKey: Self.altIRKKey) ?? ""
        let ctx = Unmanaged.passRetained(self).toOpaque()

        DispatchQueue.global(qos: .userInitiated).async {
            var result = ALPairResult()
            let rc: Int32 = bind.withCString { bindC in
                name.withCString { nameC in
                    model.withCString { modelC in
                        outPath.withCString { outC in
                            altIRK.withCString { irkC in
                                al_pairing_run_host(
                                    bindC, 0, nameC, modelC, outC, irkC,
                                    pairReadyCallback, pairPinCallback, ctx, &result
                                )
                            }
                        }
                    }
                }
            }

            let error = cString(result.error)
            let deviceName = cString(result.device_name)
            let issuedIRK = cString(result.host_alt_irk_hex)
            let reportedPath = cString(result.pairing_file_path)
            al_pairing_result_free(&result)

            DispatchQueue.main.async {
                let controller = Unmanaged<PairingController>.fromOpaque(ctx).takeUnretainedValue()
                controller.finishPairing(
                    attemptID: attemptID,
                    rc: rc,
                    error: error,
                    deviceName: deviceName,
                    issuedIRK: issuedIRK,
                    reportedPath: reportedPath,
                    fallbackPath: outPath
                )
                Unmanaged<PairingController>.fromOpaque(ctx).release()
            }
        }
    }

    private func finishPairing(
        attemptID: UUID,
        rc: Int32,
        error: String,
        deviceName: String,
        issuedIRK: String,
        reportedPath: String,
        fallbackPath: String
    ) {
        guard attemptID == self.attemptID else { return }

        stopAdvertising()
        running = false
        pairingPIN = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            self?.keepAlive.stopAll()
        }

        guard rc == 0 else {
            statusText = "Pairing failed: \(error.isEmpty ? "rc=\(rc)" : error)"
            LogCenter.shared.append("[FlagLift] pairing failed: \(error.isEmpty ? "rc=\(rc)" : error)")
            return
        }

        if !issuedIRK.isEmpty {
            UserDefaults.standard.set(issuedIRK, forKey: Self.altIRKKey)
        }

        let sourcePath = reportedPath.isEmpty ? fallbackPath : reportedPath
        let canonical = Self.syncCanonicalPairingFile(from: sourcePath)
        let attributes = try? FileManager.default.attributesOfItem(atPath: canonical)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0

        guard size > 0 else {
            statusText = "Pairing failed: empty pairing file"
            return
        }

        let name = deviceName.isEmpty ? "iPhone" : deviceName
        pairedDeviceName = name
        UserDefaults.standard.set(name, forKey: Self.deviceNameKey)
        refresh()
        statusText = "Paired: \(name) (\(size) B)"
        LogCenter.shared.append("[FlagLift] paired with \(name), pairing file \(size) bytes")
    }

    // MARK: - Bonjour advertising

    fileprivate func startAdvertising(serviceID: String, port: Int32, txt: [String: Data]) {
        stopAdvertising()
        let service = NetService(
            domain: "",
            type: "_remotepairing-pairable-host._tcp.",
            name: serviceID,
            port: port
        )
        service.setTXTRecord(NetService.data(fromTXTRecord: txt))
        service.publish()
        netService = service
        statusText = "Advertising — open Settings › Privacy & Security › Developer Mode"
    }

    fileprivate func presentPin(_ pin: String) {
        pairingPIN = pin
        statusText = "Enter PIN \(pin) in Settings › Privacy & Security › Developer Mode › Pair with FlagLift"
    }

    private func stopAdvertising() {
        netService?.stop()
        netService = nil
    }
}

// MARK: - C callbacks

private let pairReadyCallback: ALPairReadyCb = { ctx, serviceID, port, keys, vals, count in
    guard let ctx, let serviceID else { return }
    let controller = Unmanaged<PairingController>.fromOpaque(ctx).takeUnretainedValue()
    let identifier = String(cString: serviceID)

    var txt: [String: Data] = [:]
    if let keys, let vals {
        for index in 0..<Int(count) {
            guard let key = keys[index], let value = vals[index] else { continue }
            txt[String(cString: key)] = Data(String(cString: value).utf8)
        }
    }

    DispatchQueue.main.async {
        controller.startAdvertising(serviceID: identifier, port: Int32(port), txt: txt)
    }
}

private let pairPinCallback: ALPairPinCb = { pin, ctx in
    guard let pin, let ctx else { return }
    let controller = Unmanaged<PairingController>.fromOpaque(ctx).takeUnretainedValue()
    let pinString = String(cString: pin)
    DispatchQueue.main.async {
        controller.presentPin(pinString)
    }
}

private func cString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
    guard let pointer else { return "" }
    return String(cString: pointer)
}
