import Foundation
import Combine
import CoreFoundation

enum SolariumError: LocalizedError {
    case hotd0gUnavailable(code: Int64, status: String, identity: String?)
    case preferencesUnreadable(String)
    case preferencesUnwritable(String)
    case verificationFailed(String)

    var errorDescription: String? {
        switch self {
        case let .hotd0gUnavailable(code, status, identity):
            var text = "Path grant failed: \(status)"
            if let identity, !identity.isEmpty {
                text += "\n\(identity)"
            }
            return text
        case let .preferencesUnreadable(message):
            return "Could not read .GlobalPreferences.plist: \(message)"
        case let .preferencesUnwritable(message):
            return "Could not write .GlobalPreferences.plist: \(message)"
        case let .verificationFailed(message):
            return "Preferences write was not verified: \(message)"
        }
    }
}

/// Writes the iOS 27 Liquid Glass switches into the real .GlobalPreferences.plist
/// copies. Nugget/lara/WorkPlot show the system domain used on iOS 27 is
/// /var/Managed Preferences/mobile/.GlobalPreferences.plist; the mobile Library
/// Preferences copy is written as well. Both need sandbox grants outside the
/// normal app container, obtained through hotd0g.
final class SolariumManager: ObservableObject {
    struct Target: Identifiable, Hashable {
        let id: String
        let label: String
        let grantRoot: String
        let path: String
    }

    static let targets: [Target] = [
        Target(
            id: "managed",
            label: "Managed Preferences",
            grantRoot: "/private/var/Managed Preferences/mobile",
            path: "/private/var/Managed Preferences/mobile/.GlobalPreferences.plist"
        ),
        Target(
            id: "mobile-library",
            label: "mobile Library Preferences",
            grantRoot: "/private/var/mobile/Library",
            path: "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
        )
    ]

    static let preferencesPath = "/private/var/Managed Preferences/mobile/.GlobalPreferences.plist"

    struct ToggleSpec: Identifiable, Hashable {
        let id: String
        let title: String
        let detail: String
        let primary: Bool
    }

    static let disableGlassKeys = [
        "com.apple.SwiftUI.DisableSolarium",
        "SolariumForceFallback"
    ]

    static let toggles: [ToggleSpec] = [
        ToggleSpec(
            id: "com.apple.SwiftUI.DisableSolarium",
            title: "Disable Liquid Glass (SwiftUI)",
            detail: "System-wide SwiftUI opt-out. The original Nugget Disable Solarium switch.",
            primary: true
        ),
        ToggleSpec(
            id: "SolariumForceFallback",
            title: "Solarium Force Fallback",
            detail: "Forces the pre-Liquid Glass rendering path. Paired with DisableSolarium; the two most reliable switches.",
            primary: true
        ),
        ToggleSpec(
            id: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck",
            title: "Ignore Solarium Linked-On Check",
            detail: "Optional: lets older linked SDK paths bypass the glass gate.",
            primary: false
        ),
        ToggleSpec(
            id: "SBDisallowGlassTime",
            title: "No Liquid Clock",
            detail: "Optional SpringBoard key: disallow the glass lock-screen clock.",
            primary: false
        ),
        ToggleSpec(
            id: "SBDisableGlassDock",
            title: "No Liquid Dock",
            detail: "Optional SpringBoard key: disallow the glass Dock.",
            primary: false
        ),
        ToggleSpec(
            id: "SBDisallowGlassButtons",
            title: "No Liquid Glass Buttons",
            detail: "Optional SpringBoard key: disallow glass buttons.",
            primary: false
        ),
        ToggleSpec(
            id: "SBDisallowGlassLockScreen",
            title: "No Liquid Glass Lock Screen",
            detail: "Optional SpringBoard key: disallow glass on the Lock Screen.",
            primary: false
        )
    ]

    @Published private(set) var hasAccess = false
    @Published private(set) var isReading = false
    @Published private(set) var isWriting = false
    @Published private(set) var carrierReady = false
    @Published private(set) var carrierStateText = "Unknown"
    @Published private(set) var appGroups: [String] = []
    @Published private(set) var hotd0gStatusText = "Not probed yet"
    @Published private(set) var identityProblem: String?
    @Published private(set) var preferencesExists = false
    @Published private(set) var pending: [String: Bool] = [:]
    @Published private(set) var loadedValues: [String: Bool] = [:]
    @Published private(set) var lastBackupName: String?
    @Published private(set) var targetStatusLines: [String] = []
    @Published private(set) var readableTargets: Set<String> = []
    @Published var statusText = "Not connected to mobile preferences."
    @Published var errorText: String?

    private var grantHandles: [String: Int64] = [:]
    private let lock = NSLock()

    // MARK: - hotd0g state

    func refreshHotd0gState() {
        appGroups = fl_app_groups()
        let state = wq_hotdog_carrier_state().rawValue
        switch state {
        case 2:
            carrierStateText = "Ready"
        case 1:
            carrierStateText = "Unchecked — will search on first grant"
        default:
            carrierStateText = "Missing — choose a folder under On My iPhone as carrier"
        }
        carrierReady = wq_hotdog_has_carrier()
        hotd0gStatusText = wq_hotdog_status()
        identityProblem = wq_hotdog_identity_problem()
        if appGroups.isEmpty && !identityProblem.isNullOrEmpty {
            errorText = identityProblem
        }
    }

    /// Supplies a FileProvider carrier bookmark from a folder the user picked
    /// under On My iPhone / iCloud Drive. The folder itself is not read.
    @discardableResult
    func setCarrierFolder(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let ok = wq_hotdog_set_carrier_url(url)
        refreshHotd0gState()
        if ok {
            errorText = nil
            statusText = "Carrier folder saved: \(url.lastPathComponent). Tap Read preferences."
            LogCenter.shared.append("[FlagLift] hotd0g carrier saved: \(url.path)")
        } else {
            errorText = "hotd0g rejected that carrier folder. Choose a folder under On My iPhone in the Files app (or initialize iCloud Drive) and try again. \(wq_hotdog_status())"
        }
        return ok
    }

    private func ensureGrant(for root: String) throws {
        lock.lock()
        let existing = grantHandles[root] ?? -1
        lock.unlock()
        if existing >= 0 { return }

        // worse_query first: works inside LiveContainer / any App Group signed
        // build and needs no FileProvider carrier.
        let wqHandle = fl_worse_query_grant(root)
        if wqHandle >= 0 {
            lock.lock()
            grantHandles[root] = wqHandle
            lock.unlock()
            LogCenter.shared.append("[FlagLift] worse_query granted \(root) (handle \(wqHandle))")
            return
        }
        let wqDetail = fl_worse_query_status()

        // hotd0g fallback (needs a FileProvider carrier on iOS 27).
        let hdHandle = wq_hotdog_token(root)
        if hdHandle >= 0 {
            lock.lock()
            grantHandles[root] = hdHandle
            lock.unlock()
            LogCenter.shared.append("[FlagLift] hotd0g granted \(root) (handle \(hdHandle))")
            return
        }
        let hdStatus = wq_hotdog_status()
        let identity = wq_hotdog_identity_problem()
        let detail = "worse_query: \(wqDetail)\nhotd0g (code \(hdHandle)): \(hdStatus)"
        LogCenter.shared.append("[FlagLift] grant failed for \(root): \(detail.replacingOccurrences(of: "\n", with: " | "))")
        throw SolariumError.hotd0gUnavailable(code: hdHandle, status: detail, identity: identity)
    }

    private static func boolFrom(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if type(of: value) == Bool.self, let bool = value as? Bool {
            return bool
        }
        return nil
    }

    private func readPreferencesDict(at path: String) throws -> (dict: [String: Any], data: Data?) {
        let url = URL(fileURLWithPath: path)
        let data: Data?
        do {
            data = try Data(contentsOf: url)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                return ([:], nil)
            }
            throw SolariumError.preferencesUnreadable("\(path): \(error.localizedDescription)")
        }

        guard let data else { return ([:], nil) }
        guard !data.isEmpty else { return ([:], data) }

        do {
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = object as? [String: Any] else {
                throw SolariumError.preferencesUnreadable("\(path): root is not a dictionary")
            }
            return (dict, data)
        } catch let error as SolariumError {
            throw error
        } catch {
            throw SolariumError.preferencesUnreadable("\(path): \(error.localizedDescription)")
        }
    }

    private func writePreferencesData(_ data: Data, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            // Atomic rename can be refused in a granted directory; direct write
            // still preserves the inode/ownership and works with the extension.
            try data.write(to: url, options: [])
        }
    }

    // MARK: - Read

    func readPreferences() {
        guard !isReading, !isWriting else { return }
        isReading = true
        errorText = nil
        statusText = "Reading .GlobalPreferences.plist from both domains…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            struct ReadResult {
                let target: Target
                let dict: [String: Any]
                let data: Data?
                let line: String
                let ok: Bool
            }

            var results: [ReadResult] = []
            for target in Self.targets {
                do {
                    try self.ensureGrant(for: target.grantRoot)
                    let (dict, data) = try self.readPreferencesDict(at: target.path)
                    let count = Self.toggles.filter { Self.boolFrom(dict[$0.id]) == true }.count
                    let fileName = URL(fileURLWithPath: target.path).lastPathComponent
                    let line = data == nil
                        ? "\(target.label): \(fileName) does not exist yet"
                        : "\(target.label): read \(fileName) (\(data?.count ?? 0) bytes, \(count) known keys true)"
                    results.append(ReadResult(target: target, dict: dict, data: data, line: line, ok: true))
                } catch {
                    results.append(ReadResult(
                        target: target,
                        dict: [:],
                        data: nil,
                        line: "\(target.label): FAILED — \(error.localizedDescription)",
                        ok: false
                    ))
                }
            }

            // Managed Preferences is the domain Nugget/lara write; prefer it
            // for displayed values, fall back to mobile Library if needed.
            let authoritative = results.first { $0.target.id == "managed" && $0.ok }
                ?? results.first { $0.ok }
            let dict = authoritative?.dict ?? [:]
            var diskValues: [String: Bool] = [:]
            for spec in Self.toggles {
                diskValues[spec.id] = Self.boolFrom(dict[spec.id]) ?? false
            }

            let lines = results.map(\.line)
            let readable = Set(results.filter { $0.ok }.map { $0.target.id })
            let managedOK = results.first { $0.target.id == "managed" }?.ok ?? false

            DispatchQueue.main.async {
                self.isReading = false
                self.hasAccess = !readable.isEmpty
                self.readableTargets = readable
                self.preferencesExists = results.contains { $0.data != nil }
                self.loadedValues = diskValues
                self.pending = diskValues
                self.targetStatusLines = lines
                self.refreshHotd0gState()

                if let authoritative {
                    self.statusText = "Read \(authoritative.target.label) — \(diskValues.values.filter { $0 }.count) of \(Self.toggles.count) known keys true."
                    self.errorText = nil
                } else {
                    self.statusText = "Reading preferences failed for both domains."
                    self.errorText = lines.joined(separator: "\n")
                }
                if managedOK == false && !readable.isEmpty {
                    let managedLine = lines.first { $0.hasPrefix("Managed Preferences:") } ?? "Managed Preferences unavailable"
                    self.errorText = "Managed Preferences is not reachable, so the system-wide Solarium switches may not take effect. \(managedLine)"
                }
                for line in lines {
                    LogCenter.shared.append("[FlagLift] \(line)")
                }
            }
        }
    }

    // MARK: - Edit / apply

    func isPrimaryEnabled() -> Bool {
        Self.disableGlassKeys.allSatisfy { pending[$0] == true }
    }

    func setPrimaryEnabled(_ enabled: Bool) {
        for key in Self.disableGlassKeys {
            pending[key] = enabled
        }
    }

    func setToggle(id: String, enabled: Bool) {
        pending[id] = enabled
    }

    func hasPendingChanges() -> Bool {
        Self.toggles.contains { (pending[$0.id] ?? false) != (loadedValues[$0.id] ?? false) }
    }

    func applyPending() {
        guard !isReading, !isWriting else { return }
        let wanted = pending
        isWriting = true
        errorText = nil
        statusText = "Writing .GlobalPreferences.plist to both domains…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            struct WriteResult {
                let target: Target
                let ok: Bool
                let changed: Int
                let dict: [String: Any]
                let data: Data?
                let line: String
            }

            var results: [WriteResult] = []
            var lastBackup: String?

            for target in Self.targets {
                do {
                    try self.ensureGrant(for: target.grantRoot)
                    let (original, originalData) = try self.readPreferencesDict(at: target.path)

                    if let originalData {
                        let saved = try? BackupStore.shared.save(
                            data: originalData,
                            filename: target.id == "managed" ? "ManagedGlobalPreferences.plist" : "MobileGlobalPreferences.plist",
                            label: "pre-write"
                        )
                        if let saved { lastBackup = saved.lastPathComponent }
                    }

                    var updated = original
                    var changedKeys: [String: Bool] = [:]
                    for spec in Self.toggles {
                        let wasOn = Self.boolFrom(original[spec.id]) ?? false
                        let wantOn = wanted[spec.id] ?? false
                        if wantOn != wasOn {
                            updated[spec.id] = wantOn
                            changedKeys[spec.id] = wantOn
                        }
                    }

                    if changedKeys.isEmpty {
                        results.append(WriteResult(
                            target: target, ok: true, changed: 0, dict: original, data: originalData,
                            line: "\(target.label): already up to date"
                        ))
                        continue
                    }

                    let data: Data
                    do {
                        data = try PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0)
                    } catch {
                        throw SolariumError.preferencesUnwritable("serialize: \(error.localizedDescription)")
                    }

                    var verified = false
                    var lastError: String?
                    for attempt in 1...4 {
                        do {
                            try self.writePreferencesData(data, to: target.path)
                            Thread.sleep(forTimeInterval: 0.4)
                            let (check, _) = try self.readPreferencesDict(at: target.path)
                            let ok = changedKeys.allSatisfy { pair in
                                (Self.boolFrom(check[pair.key]) ?? false) == pair.value
                            }
                            if ok {
                                verified = true
                                LogCenter.shared.append("[FlagLift] \(target.label) write verified (attempt \(attempt))")
                                break
                            }
                            lastError = "file read back without the written values (cfprefsd may have replaced it)"
                        } catch {
                            lastError = error.localizedDescription
                        }
                        if attempt < 4 { Thread.sleep(forTimeInterval: 0.4) }
                    }

                    if verified {
                        let (final, finalData) = try self.readPreferencesDict(at: target.path)
                        results.append(WriteResult(
                            target: target, ok: true, changed: changedKeys.count, dict: final, data: finalData,
                            line: "\(target.label): wrote and verified \(changedKeys.count) key change(s)"
                        ))
                    } else {
                        results.append(WriteResult(
                            target: target, ok: false, changed: 0, dict: original, data: originalData,
                            line: "\(target.label): WRITE NOT VERIFIED — \(lastError ?? "unknown error")"
                        ))
                    }
                } catch {
                    results.append(WriteResult(
                        target: target, ok: false, changed: 0, dict: [:], data: nil,
                        line: "\(target.label): FAILED — \(error.localizedDescription)"
                    ))
                }
            }

            let authoritative = results.first { $0.target.id == "managed" && $0.ok }
                ?? results.first { $0.ok }
            let dict = authoritative?.dict ?? [:]
            var diskValues: [String: Bool] = [:]
            for spec in Self.toggles {
                diskValues[spec.id] = Self.boolFrom(dict[spec.id]) ?? false
            }

            let lines = results.map(\.line)
            let readable = Set(results.filter { $0.ok }.map { $0.target.id })
            let managedResult = results.first { $0.target.id == "managed" }
            let anyOK = results.contains { $0.ok && $0.changed > 0 }

            DispatchQueue.main.async {
                self.isWriting = false
                self.hasAccess = !readable.isEmpty
                self.readableTargets = readable
                self.lastBackupName = lastBackup
                self.loadedValues = diskValues
                self.pending = diskValues
                self.targetStatusLines = lines
                self.refreshHotd0gState()

                if managedResult?.ok == true && anyOK {
                    self.errorText = nil
                    self.statusText = "Saved and verified \(lines.filter { $0.contains("wrote") }.joined(separator: "; ")). Force-restart the iPhone now: Volume Up, Volume Down, hold Side button until the Apple logo. Do not just respring."
                } else if anyOK {
                    self.statusText = "Wrote at least one domain, but Managed Preferences did not verify."
                    self.errorText = "Managed Preferences is the domain iOS reads for Solarium. Without it, the visual change may not apply.\n" + lines.joined(separator: "\n")
                } else {
                    self.statusText = "Applying preferences did not verify."
                    self.errorText = lines.joined(separator: "\n")
                }
                for line in lines {
                    LogCenter.shared.append("[FlagLift] \(line)")
                }
            }
        }
    }
}

private extension Optional where Wrapped == String {
    var isNullOrEmpty: Bool {
        guard let self else { return true }
        return self.isEmpty
    }
}
