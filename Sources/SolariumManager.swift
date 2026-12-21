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
            var text = "hotd0g grant failed (code \(code)): \(status)"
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

/// Writes the iOS 27 Liquid Glass switches into the mobile user's real
/// .GlobalPreferences.plist using hotd0g's sandbox extension for
/// /private/var/mobile/Library (the route Samae/WQ Files use on iOS 27).
final class SolariumManager: ObservableObject {
    static let preferencesPath = "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist"
    static let grantPath = "/private/var/mobile/Library"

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
            detail: "Forces the pre-Liquid Glass rendering path. Paired with DisableSolarium; the two most reliable switches on iOS 27.",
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
    @Published private(set) var hotd0gStatusText = "Not probed yet"
    @Published private(set) var identityProblem: String?
    @Published private(set) var preferencesExists = false
    @Published private(set) var pending: [String: Bool] = [:]
    @Published private(set) var loadedValues: [String: Bool] = [:]
    @Published private(set) var lastBackupName: String?
    @Published var statusText = "Not connected to mobile preferences."
    @Published var errorText: String?

    private var grantHandle: Int64 = -1

    // MARK: - hotd0g state

    func refreshHotd0gState() {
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
        if !identityProblem.isNullOrEmpty {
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

    private func ensureGrant() throws {
        if grantHandle >= 0 { return }
        let handle = wq_hotdog_token(Self.grantPath)
        if handle < 0 {
            let status = wq_hotdog_status()
            let identity = wq_hotdog_identity_problem()
            DispatchQueue.main.async { [weak self] in
                self?.hasAccess = false
                self?.refreshHotd0gState()
                self?.statusText = "hotd0g grant failed."
            }
            throw SolariumError.hotd0gUnavailable(code: handle, status: status, identity: identity)
        }
        grantHandle = handle
        LogCenter.shared.append("[FlagLift] hotd0g granted \(Self.grantPath) (handle \(handle))")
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

    private func readPreferencesDict() throws -> (dict: [String: Any], data: Data?) {
        let url = URL(fileURLWithPath: Self.preferencesPath)
        let data: Data?
        do {
            data = try Data(contentsOf: url)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                return ([:], nil)
            }
            throw SolariumError.preferencesUnreadable(error.localizedDescription)
        }

        guard let data else { return ([:], nil) }
        guard !data.isEmpty else { return ([:], data) }

        do {
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            guard let dict = object as? [String: Any] else {
                throw SolariumError.preferencesUnreadable(".GlobalPreferences.plist root is not a dictionary")
            }
            return (dict, data)
        } catch let error as SolariumError {
            throw error
        } catch {
            throw SolariumError.preferencesUnreadable(error.localizedDescription)
        }
    }

    // MARK: - Read

    func readPreferences() {
        guard !isReading, !isWriting else { return }
        isReading = true
        errorText = nil
        statusText = "Reading \(Self.preferencesPath)…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.ensureGrant()
                let (dict, data) = try self.readPreferencesDict()

                var diskValues: [String: Bool] = [:]
                for spec in Self.toggles {
                    diskValues[spec.id] = Self.boolFrom(dict[spec.id]) ?? false
                }

                DispatchQueue.main.async {
                    self.isReading = false
                    self.hasAccess = true
                    self.preferencesExists = data != nil
                    self.loadedValues = diskValues
                    self.pending = diskValues
                    self.refreshHotd0gState()
                    self.statusText = data == nil
                        ? ".GlobalPreferences.plist does not exist yet; toggles start off."
                        : "Read .GlobalPreferences.plist — \(self.loadedValues.filter { $0.value }.count) of \(Self.toggles.count) known keys true."
                    LogCenter.shared.append("[FlagLift] read .GlobalPreferences.plist (\(data?.count ?? 0) bytes)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.isReading = false
                    self.errorText = error.localizedDescription
                    self.statusText = "Reading preferences failed."
                    self.refreshHotd0gState()
                    LogCenter.shared.append("[FlagLift] read preferences failed: \(error.localizedDescription)")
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
        statusText = "Writing .GlobalPreferences.plist…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try self.ensureGrant()
                let (original, originalData) = try self.readPreferencesDict()

                // Snapshot the original file before any mutation.
                if let originalData {
                    let saved = try? BackupStore.shared.save(
                        data: originalData,
                        filename: "GlobalPreferences.plist",
                        label: "pre-write"
                    )
                    DispatchQueue.main.async { self.lastBackupName = saved?.lastPathComponent }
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
                    DispatchQueue.main.async {
                        self.isWriting = false
                        self.statusText = "No preference changes to write."
                    }
                    return
                }

                let data: Data
                do {
                    data = try PropertyListSerialization.data(
                        fromPropertyList: updated,
                        format: .binary,
                        options: 0
                    )
                } catch {
                    throw SolariumError.preferencesUnwritable("serialize: \(error.localizedDescription)")
                }

                let url = URL(fileURLWithPath: Self.preferencesPath)
                var verified = false
                var lastError: String?

                for attempt in 1...3 {
                    do {
                        try data.write(to: url, options: [.atomic])
                        Thread.sleep(forTimeInterval: 0.45)
                        let (check, _) = try self.readPreferencesDict()
                        let ok = changedKeys.allSatisfy { pair in
                            (Self.boolFrom(check[pair.key]) ?? false) == pair.value
                        }
                        if ok {
                            verified = true
                            LogCenter.shared.append("[FlagLift] .GlobalPreferences write verified (attempt \(attempt))")
                            break
                        }
                        lastError = "cfprefsd or another writer replaced the file before verification"
                    } catch let error as SolariumError {
                        lastError = error.localizedDescription
                    } catch {
                        lastError = error.localizedDescription
                    }
                    if attempt < 3 {
                        Thread.sleep(forTimeInterval: 0.5)
                    }
                }

                guard verified else {
                    throw SolariumError.verificationFailed(lastError ?? "keys did not read back with the written values")
                }

                let (final, finalData) = try self.readPreferencesDict()
                var diskValues: [String: Bool] = [:]
                for spec in Self.toggles {
                    diskValues[spec.id] = Self.boolFrom(final[spec.id]) ?? false
                }

                DispatchQueue.main.async {
                    self.isWriting = false
                    self.hasAccess = true
                    self.preferencesExists = finalData != nil
                    self.loadedValues = diskValues
                    self.pending = diskValues
                    self.errorText = nil
                    self.refreshHotd0gState()
                    let turnedOn = changedKeys.values.contains(true)
                    if turnedOn {
                        self.statusText = "Saved and verified \(changedKeys.count) preference change(s) on disk. Force-restart the iPhone now to apply (do not just respring). If it reverts, apply again and force-restart immediately."
                    } else {
                        self.statusText = "Saved and verified \(changedKeys.count) preference change(s) on disk. Force-restart the iPhone now (do not just respring) so cfprefsd does not flush the old values back."
                    }
                    LogCenter.shared.append("[FlagLift] applied .GlobalPreferences keys: \(changedKeys)")
                }
            } catch {
                DispatchQueue.main.async {
                    self.isWriting = false
                    self.errorText = error.localizedDescription
                    self.statusText = "Applying preferences failed."
                    self.refreshHotd0gState()
                    LogCenter.shared.append("[FlagLift] apply preferences failed: \(error.localizedDescription)")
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
