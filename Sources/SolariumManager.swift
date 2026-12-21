import Foundation
import Combine
import CoreFoundation
import Darwin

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
            return "Could not read preferences: \(message)"
        case let .preferencesUnwritable(message):
            return "Could not write preferences: \(message)"
        case let .verificationFailed(message):
            return "Preferences write was not verified: \(message)"
        }
    }
}

/// Writes the iOS 27 Liquid Glass switches into the real preference files.
///
/// Two preference domains matter:
///  - `.GlobalPreferences` (all UIKit / SwiftUI / DesignLibrary keys, plus the
///    SB* keys through the NSGlobalDomain search chain)
///  - `com.apple.springboard` (the native home of SBHomeScreenDefaults keys such
///    as SBDisableSpecularEverywhere and SBDisableFolderSpecular; iOS 27 is
///    inconsistent about inheriting them from GlobalPreferences)
///
/// Both the mobile Library Preferences copy and the Managed Preferences copy are
/// written when reachable (Nugget/lara use Managed Preferences; v1.2.0/Facet use
/// the mobile Library copy, which is the one that works after respring on iOS 27).
///
/// Direct plist edits bypass cfprefsd, which caches shared domains in RAM and can
/// overwrite the file or serve stale values to a freshly-respawned SpringBoard.
/// Every read/write therefore flushes cfprefsd through
/// `_CFPreferencesFlushCachesForIdentifier` (the same XPC op Facet uses) and
/// re-asserts changed files over several rounds, like Samae's UIKit writer.
final class SolariumManager: ObservableObject {
    enum PreferenceDomain: String {
        case global = ".GlobalPreferences"
        case springboard = "com.apple.springboard"

        var plistName: String { rawValue + ".plist" }
    }

    struct Target: Identifiable, Hashable {
        let id: String
        let label: String
        let grantRoot: String
        let path: String
        let domain: PreferenceDomain
        let backupBaseName: String
    }

    static let targets: [Target] = [
        Target(
            id: "managed-global",
            label: "Managed · .GlobalPreferences",
            grantRoot: "/private/var/Managed Preferences/mobile",
            path: "/private/var/Managed Preferences/mobile/.GlobalPreferences.plist",
            domain: .global,
            backupBaseName: "ManagedGlobalPreferences"
        ),
        Target(
            id: "mobile-global",
            label: "mobile Library · .GlobalPreferences",
            grantRoot: "/private/var/mobile/Library",
            path: "/private/var/mobile/Library/Preferences/.GlobalPreferences.plist",
            domain: .global,
            backupBaseName: "MobileGlobalPreferences"
        ),
        Target(
            id: "managed-springboard",
            label: "Managed · com.apple.springboard",
            grantRoot: "/private/var/Managed Preferences/mobile",
            path: "/private/var/Managed Preferences/mobile/com.apple.springboard.plist",
            domain: .springboard,
            backupBaseName: "ManagedSpringBoard"
        ),
        Target(
            id: "mobile-springboard",
            label: "mobile Library · com.apple.springboard",
            grantRoot: "/private/var/mobile/Library",
            path: "/private/var/mobile/Library/Preferences/com.apple.springboard.plist",
            domain: .springboard,
            backupBaseName: "MobileSpringBoard"
        )
    ]

    static let preferencesPath = "/private/var/Managed Preferences/mobile/.GlobalPreferences.plist"

    enum Category: String {
        case primary
        case borders
        case optional
    }

    struct ToggleSpec: Identifiable, Hashable {
        let id: String
        let title: String
        let detail: String
        let category: Category
        /// A double key whose "on" value is 0.0.
        var isNumericZero: Bool = false
        /// Boolean keys normally turn on by writing `true`; a few (SolariumAllowHDR)
        /// turn the feature off by writing `false`.
        var onBoolValue: Bool = true

        var isSpringBoardKey: Bool { id.hasPrefix("SB") }

        func applies(to domain: PreferenceDomain) -> Bool {
            if domain == .global { return true }
            return isSpringBoardKey
        }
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
            category: .primary
        ),
        ToggleSpec(
            id: "SolariumForceFallback",
            title: "Solarium Force Fallback",
            detail: "Forces the pre-Liquid Glass rendering path. Paired with DisableSolarium; the two most reliable switches.",
            category: .primary
        ),
        ToggleSpec(
            id: "UISolariumFloatingContentViewUnfocusedBorderOpacity",
            title: "Zero unfocused border opacity",
            detail: "Writes 0.0. Removes the outline border on UIKit floating content views — the remaining Control Center tile borders.",
            category: .borders,
            isNumericZero: true
        ),
        ToggleSpec(
            id: "UISolariumFloatingContentViewUnfocusedBorderWidth",
            title: "Zero unfocused border width",
            detail: "Writes 0.0 (default is 1.0). Removes the border stroke itself, so no outline is left even where the opacity key is ignored.",
            category: .borders,
            isNumericZero: true
        ),
        ToggleSpec(
            id: "UISolariumFloatingContentViewSpecularHighlightOpacity",
            title: "Zero specular highlight opacity",
            detail: "Writes 0.0. Removes the bright specular highlight edge on Control Center / floating UI.",
            category: .borders,
            isNumericZero: true
        ),
        ToggleSpec(
            id: "SBDisableFolderSpecular",
            title: "Remove folder rim highlight",
            detail: "Strips the specular highlight border around Home Screen folders while keeping glass blur. Written to GlobalPreferences and com.apple.springboard.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBUseFlatIconsEverywhere",
            title: "Flat Home Screen icons",
            detail: "Disables layered glass sheen on app icons; targets the remaining icon edge borders. Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBDisableSpecularEverywhere",
            title: "Remove specular highlights everywhere",
            detail: "Suppresses Liquid Glass specular shine rims across all SpringBoard surfaces (CC, folders, icons, Dock, widgets). Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBDisableSpecularEverywhereUsingLSSAssertion",
            title: "Specular removal LSS assertion",
            detail: "Companion SpringBoard key Facet sets together with SBDisableSpecularEverywhere; also disables moving specular reflections.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBDisableDockSpecular",
            title: "Remove Dock rim highlight",
            detail: "Strips the bright specular border on the Home Screen Dock. Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBDisableWidgetSpecular",
            title: "Remove widget rim highlight",
            detail: "Strips the specular highlight rim around Home Screen widgets. Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBExcludeAllClearGlassShadows",
            title: "Remove clear glass drop shadows",
            detail: "Removes the dark drop shadows behind clear Liquid Glass elements. Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SBDisallowGlassButtons",
            title: "Disallow glass buttons",
            detail: "Stops SpringBoard buttons (including Control Center controls) from using the Liquid Glass material. Written to both domains.",
            category: .borders
        ),
        ToggleSpec(
            id: "SolariumDisableOuterRefraction",
            title: "Disable outer refraction rim",
            detail: "Removes the bright refraction/edge bending around Liquid Glass surfaces — the remaining shiny outline on folders, icons and panels.",
            category: .borders
        ),
        ToggleSpec(
            id: "SolariumAllowHDR",
            title: "Disable Solarium HDR shine",
            detail: "Writes false. Stops Liquid Glass surfaces from using extra-bright HDR specular highlights.",
            category: .borders,
            onBoolValue: false
        ),
        ToggleSpec(
            id: "SBDisableGlassDock",
            title: "Disable Liquid Glass Dock",
            detail: "Reverts the Home Screen Dock from Liquid Glass back to the classic frosted blur bar. Written to both domains.",
            category: .optional
        ),
        ToggleSpec(
            id: "SBDisallowGlassTime",
            title: "No Liquid Clock",
            detail: "Disallows the Liquid Glass lock-screen clock. Written to both domains.",
            category: .optional
        ),
        ToggleSpec(
            id: "SBDisallowGlassLockScreen",
            title: "No Liquid Glass Lock Screen",
            detail: "Turns off Liquid Glass treatment across Lock Screen controls. Written to both domains.",
            category: .optional
        ),
        ToggleSpec(
            id: "SBExcludeDockShadow",
            title: "Remove Dock shadow",
            detail: "Removes the dark shadow beneath the Home Screen Dock. Written to both domains.",
            category: .optional
        ),
        ToggleSpec(
            id: "SBExcludeSearchShadow",
            title: "Remove Search button shadow",
            detail: "Removes the dark shadow beneath the Home Screen Search button. Written to both domains.",
            category: .optional
        ),
        ToggleSpec(
            id: "UISolariumForceFallback",
            title: "UIKit Solarium Force Fallback",
            detail: "UIKit-side companion for SolariumForceFallback; frosted gray fallback material.",
            category: .optional
        ),
        ToggleSpec(
            id: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck",
            title: "Ignore Solarium Linked-On Check",
            detail: "Lets older linked SDK paths pass the glass gate. Usually off when disabling Liquid Glass.",
            category: .optional
        )
    ]

    static var borderKeys: [String] {
        toggles.filter { $0.category == .borders }.map { $0.id }
    }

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
    @Published private(set) var needsSyncKeys: Set<String> = []
    @Published private(set) var lastBackupName: String?
    @Published private(set) var targetStatusLines: [String] = []
    @Published private(set) var readableTargets: Set<String> = []
    @Published private(set) var cfprefsdFlushAvailable = false
    @Published var statusText = "Not connected to mobile preferences."
    @Published var errorText: String?

    private var grantHandles: [String: Int64] = [:]
    private let lock = NSLock()

    // MARK: - cfprefsd synchronization

    private typealias CFPreferencesFlushFn = @convention(c) (CFString, CFString) -> Void

    private static let cfPrefsFlushFn: CFPreferencesFlushFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let sym = dlsym(rtldDefault, "_CFPreferencesFlushCachesForIdentifier") else {
            return nil
        }
        return unsafeBitCast(sym, to: CFPreferencesFlushFn.self)
    }()

    /// Asks cfprefsd (`handleFlushSourceForDomainMessage:`, XPC op 4) to flush
    /// pending dirty values, drop its cached `_plist`/fd, and bump the shared
    /// memory generation counter so running processes (including a freshly
    /// respawned SpringBoard) reload from disk.
    /// Returns false when the private symbol is unavailable on this OS build.
    @discardableResult
    private static func flushPreferencesDaemon(domain: PreferenceDomain) -> Bool {
        guard let flush = cfPrefsFlushFn else { return false }
        if domain == .global {
            flush(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser)
        } else {
            flush(domain.rawValue as CFString, kCFPreferencesCurrentUser)
        }
        return true
    }

    private static func probePreferenceDomain(domain: PreferenceDomain, key: String? = nil) {
        guard let key, !key.isEmpty else { return }
        if domain == .global {
            _ = CFPreferencesCopyValue(
                key as CFString,
                kCFPreferencesAnyApplication,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        } else {
            _ = CFPreferencesCopyValue(
                key as CFString,
                domain.rawValue as CFString,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
        }
    }

    // MARK: - hotd0g state

    func refreshHotd0gState() {
        appGroups = fl_app_groups()
        cfprefsdFlushAvailable = Self.cfPrefsFlushFn != nil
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

    private static func isZeroNumber(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return false
        }
        return number.doubleValue == 0.0
    }

    private static func toggleValue(_ spec: ToggleSpec, in dict: [String: Any]) -> Bool {
        if spec.isNumericZero { return isZeroNumber(dict[spec.id]) }
        guard let value = boolFrom(dict[spec.id]) else { return false }
        return value == spec.onBoolValue
    }

    private func readPreferencesDict(at path: String, domain: PreferenceDomain, flush: Bool = true) throws -> (dict: [String: Any], data: Data?) {
        let url = URL(fileURLWithPath: path)
        if flush {
            Self.flushPreferencesDaemon(domain: domain)
        }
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

    /// Direct (non-atomic) write through the granted directory. Atomic writes
    /// create a random temp file in the same directory, which the narrow path
    /// grant does not always cover on iOS 17/18; direct writes reuse the real
    /// file path and preserve ownership/inode.
    private func writePreferencesData(_ data: Data, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        do {
            try data.write(to: url, options: [])
        } catch {
            // Some managed-preference locations only accept an atomic replace.
            try data.write(to: url, options: [.atomic])
        }
    }

    private struct TargetState {
        let target: Target
        let dict: [String: Any]
        let data: Data?
        let line: String
        let ok: Bool
    }

    private func computeLoadedState(from states: [TargetState]) -> (values: [String: Bool], needsSync: Set<String>) {
        let okStates = states.filter { $0.ok }
        var values: [String: Bool] = [:]
        var needsSync: Set<String> = []
        for spec in Self.toggles {
            // Compare only copies that actually exist. A missing domain file is
            // not a conflicting value; it simply inherits the system default.
            let applicable = okStates.filter { $0.target.domain.supports(spec) && $0.data != nil }
            guard !applicable.isEmpty else {
                values[spec.id] = false
                continue
            }
            let statesForSpec = applicable.map { Self.toggleValue(spec, in: $0.dict) }
            values[spec.id] = statesForSpec.contains(true)
            if Set(statesForSpec).count > 1 {
                needsSync.insert(spec.id)
            }
        }
        return (values, needsSync)
    }

    private func statusLine(for state: TargetState) -> String {
        let target = state.target
        let specs = Self.toggles.filter { target.domain.supports($0) }
        let active = specs.filter { Self.toggleValue($0, in: state.dict) }.count
        let fileName = URL(fileURLWithPath: target.path).lastPathComponent
        if let data = state.data {
            return "\(target.label): read \(fileName) (\(data.count) bytes, \(active)/\(specs.count) relevant keys true)"
        }
        return "\(target.label): \(fileName) does not exist yet (0/\(specs.count) keys)"
    }

    // MARK: - Read

    func readPreferences() {
        guard !isReading, !isWriting else { return }
        isReading = true
        errorText = nil
        statusText = "Reading .GlobalPreferences + com.apple.springboard copies…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            var states: [TargetState] = []
            for target in Self.targets {
                do {
                    try self.ensureGrant(for: target.grantRoot)
                    let (dict, data) = try self.readPreferencesDict(at: target.path, domain: target.domain)
                    let state = TargetState(target: target, dict: dict, data: data, line: "", ok: true)
                    states.append(TargetState(target: target, dict: dict, data: data, line: self.statusLine(for: state), ok: true))
                } catch {
                    states.append(TargetState(
                        target: target,
                        dict: [:],
                        data: nil,
                        line: "\(target.label): FAILED — \(error.localizedDescription)",
                        ok: false
                    ))
                }
            }

            let (diskValues, needsSync) = self.computeLoadedState(from: states)
            let lines = states.map(\.line)
            let readable = Set(states.filter { $0.ok }.map { $0.target.id })
            let didReadAny = !readable.isEmpty

            DispatchQueue.main.async {
                self.isReading = false
                self.hasAccess = didReadAny
                self.readableTargets = readable
                self.preferencesExists = states.contains { $0.data != nil }
                self.loadedValues = diskValues
                self.pending = diskValues
                self.needsSyncKeys = needsSync
                self.targetStatusLines = lines
                self.refreshHotd0gState()

                if didReadAny {
                    let onCount = diskValues.values.filter { $0 }.count
                    let syncNote = needsSync.isEmpty ? "" : " \(needsSync.count) key(s) differ between copies — tap Apply to sync them."
                    self.statusText = "Read \(readable.count) of \(Self.targets.count) copies — \(onCount) of \(Self.toggles.count) known switches active.\(syncNote)"
                    self.errorText = lines.contains { $0.contains("FAILED") } ? lines.filter { $0.contains("FAILED") }.joined(separator: "\n") : nil
                } else {
                    self.statusText = "Reading preferences failed for every copy."
                    self.errorText = lines.joined(separator: "\n")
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
        // Turning the main disable switch on also arms the border cleanup set;
        // individual border keys can still be toggled afterwards.
        if enabled {
            for key in Self.borderKeys {
                pending[key] = true
            }
        }
    }

    func isBorderCleanupEnabled() -> Bool {
        Self.borderKeys.allSatisfy { pending[$0] == true }
    }

    func setBorderCleanupEnabled(_ enabled: Bool) {
        for key in Self.borderKeys {
            pending[key] = enabled
        }
    }

    func setToggle(id: String, enabled: Bool) {
        pending[id] = enabled
    }

    func hasPendingChanges() -> Bool {
        guard hasAccess else { return false }
        if Self.toggles.contains(where: { (pending[$0.id] ?? false) != (loadedValues[$0.id] ?? false) }) {
            return true
        }
        // A key can be true in one copy but missing in another. Keep Apply
        // available until every readable copy agrees with the pending state.
        return !needsSyncKeys.isEmpty
    }

    private func writeVerified(
        _ data: Data,
        to target: Target,
        changedSpecs: [ToggleSpec],
        wanted: [String: Bool]
    ) throws -> Bool {
        var lastError: String?
        var stableRounds = 0
        let probeKey = changedSpecs.first?.id

        for round in 1...8 {
            Self.flushPreferencesDaemon(domain: target.domain)
            try writePreferencesData(data, to: target.path)
            Self.flushPreferencesDaemon(domain: target.domain)
            Self.probePreferenceDomain(domain: target.domain, key: probeKey)
            Thread.sleep(forTimeInterval: 0.3)

            let (check, _) = try readPreferencesDict(at: target.path, domain: target.domain, flush: false)
            let matches = changedSpecs.allSatisfy { spec in
                Self.toggleValue(spec, in: check) == (wanted[spec.id] ?? false)
            }
            if matches {
                stableRounds += 1
                if stableRounds >= 2 {
                    LogCenter.shared.append("[FlagLift] \(target.label) write verified + cfprefsd synced (round \(round))")
                    return true
                }
            } else {
                stableRounds = 0
                lastError = "file read back without the written values (cfprefsd may have replaced it)"
            }
            if round < 8 { Thread.sleep(forTimeInterval: 0.3) }
        }

        // One last look in case the final re-assert landed after the loop check.
        if let finalPair = try? readPreferencesDict(at: target.path, domain: target.domain, flush: false) {
            if changedSpecs.allSatisfy({ Self.toggleValue($0, in: finalPair.dict) == (wanted[$0.id] ?? false) }) {
                return true
            }
        }
        throw SolariumError.verificationFailed("\(target.label): \(lastError ?? "file kept reverting — a running process may own this domain")")
    }

    func applyPending() {
        guard !isReading, !isWriting else { return }
        let wanted = pending
        isWriting = true
        errorText = nil
        statusText = "Writing .GlobalPreferences + com.apple.springboard copies and syncing cfprefsd…"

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
                    let (original, originalData) = try self.readPreferencesDict(at: target.path, domain: target.domain)

                    // Never create a partial Managed Preferences SpringBoard
                    // plist from scratch: that store is a whole-domain file and
                    // an incomplete copy could hide unrelated SpringBoard keys.
                    // The mobile Library SpringBoard plist (the live domain
                    // SpringBoard actually persists) is the authoritative one.
                    if target.id == "managed-springboard" && originalData == nil {
                        results.append(WriteResult(
                            target: target, ok: true, changed: 0, dict: original, data: nil,
                            line: "\(target.label): file absent (skipped; no partial Managed domain created)"
                        ))
                        continue
                    }

                    if let originalData {
                        let saved = try? BackupStore.shared.save(
                            data: originalData,
                            filename: target.backupBaseName,
                            label: "pre-write"
                        )
                        if let saved { lastBackup = saved.lastPathComponent }
                    }

                    let specs = Self.toggles.filter { target.domain.supports($0) }
                    var updated = original
                    var changedSpecs: [ToggleSpec] = []
                    for spec in specs {
                        let wasOn = Self.toggleValue(spec, in: original)
                        let wantOn = wanted[spec.id] ?? false
                        if wantOn == wasOn { continue }
                        if spec.isNumericZero {
                            if wantOn {
                                updated[spec.id] = 0.0
                            } else {
                                updated.removeValue(forKey: spec.id)
                            }
                        } else if spec.onBoolValue == false {
                            // Inverted key: enabled writes false, disabled removes
                            // the override so the system default applies again.
                            if wantOn {
                                updated[spec.id] = false
                            } else {
                                updated.removeValue(forKey: spec.id)
                            }
                        } else {
                            if wantOn {
                                updated[spec.id] = true
                            } else {
                                updated.removeValue(forKey: spec.id)
                            }
                        }
                        changedSpecs.append(spec)
                    }

                    if changedSpecs.isEmpty {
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

                    do {
                        _ = try self.writeVerified(data, to: target, changedSpecs: changedSpecs, wanted: wanted)
                        let (final, finalData) = try self.readPreferencesDict(at: target.path, domain: target.domain)
                        results.append(WriteResult(
                            target: target, ok: true, changed: changedSpecs.count, dict: final, data: finalData,
                            line: "\(target.label): wrote, verified and cfprefsd-synced \(changedSpecs.count) key change(s)"
                        ))
                    } catch {
                        results.append(WriteResult(
                            target: target, ok: false, changed: 0, dict: original, data: originalData,
                            line: "\(target.label): WRITE NOT VERIFIED — \(error.localizedDescription)"
                        ))
                    }
                } catch {
                    results.append(WriteResult(
                        target: target, ok: false, changed: 0, dict: [:], data: nil,
                        line: "\(target.label): FAILED — \(error.localizedDescription)"
                    ))
                }
            }

            // Re-read all four copies after syncing so the displayed state and
            // "needs sync" markers reflect what is actually on disk.
            var finalStates: [TargetState] = []
            for target in Self.targets {
                if let result = results.first(where: { $0.target.id == target.id }), result.ok {
                    let state = TargetState(target: target, dict: result.dict, data: result.data, line: "", ok: true)
                    finalStates.append(TargetState(target: target, dict: result.dict, data: result.data, line: self.statusLine(for: state), ok: true))
                } else if let result = results.first(where: { $0.target.id == target.id }) {
                    finalStates.append(TargetState(target: target, dict: [:], data: nil, line: result.line, ok: false))
                }
            }
            let (diskValues, needsSync) = self.computeLoadedState(from: finalStates)
            let lines = results.map(\.line)
            let readable = Set(results.filter { $0.ok }.map { $0.target.id })
            let anyOK = results.contains { $0.ok && $0.changed > 0 }
            let failedLines = results.filter { !$0.ok }.map(\.line)

            DispatchQueue.main.async {
                self.isWriting = false
                self.hasAccess = !readable.isEmpty
                self.readableTargets = readable
                self.lastBackupName = lastBackup
                self.loadedValues = diskValues
                self.pending = diskValues
                self.needsSyncKeys = needsSync
                self.targetStatusLines = lines
                self.refreshHotd0gState()

                if anyOK {
                    let wrote = results.filter { $0.ok && $0.changed > 0 }.map(\.line).joined(separator: "; ")
                    self.statusText = "Saved, verified and cfprefsd-synced: \(wrote). Respring SpringBoard (or force-restart if the UI does not refresh)."
                    self.errorText = failedLines.isEmpty ? nil : failedLines.joined(separator: "\n")
                } else if results.allSatisfy({ $0.ok }) {
                    self.statusText = "All readable copies already match the pending switches."
                    self.errorText = nil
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

private extension SolariumManager.PreferenceDomain {
    func supports(_ spec: SolariumManager.ToggleSpec) -> Bool {
        spec.applies(to: self)
    }
}

private extension Optional where Wrapped == String {
    var isNullOrEmpty: Bool {
        guard let self else { return true }
        return self.isEmpty
    }
}
