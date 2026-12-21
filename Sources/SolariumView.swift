import SwiftUI
import UniformTypeIdentifiers

struct SolariumView: View {
    @EnvironmentObject private var solarium: SolariumManager
    @State private var showCarrierPicker = false

    var body: some View {
        NavigationStack {
            List {
                accessSection
                primarySection
                borderSection
                advancedSection
                applySection
                notesSection
            }
            .navigationTitle("Solarium")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        solarium.readPreferences()
                    } label: {
                        Label("Read", systemImage: "arrow.down.doc")
                    }
                    .disabled(solarium.isReading || solarium.isWriting)
                }
            }
            .task {
                solarium.refreshHotd0gState()
            }
            .refreshable {
                solarium.readPreferences()
            }
            .fileImporter(
                isPresented: $showCarrierPicker,
                allowedContentTypes: [.folder]
            ) { result in
                switch result {
                case let .success(url):
                    _ = solarium.setCarrierFolder(url)
                case let .failure(error):
                    solarium.errorText = error.localizedDescription
                }
            }
        }
    }

    private var accessSection: some View {
        Section("hotd0g access") {
            HStack(spacing: 10) {
                let routeReady = solarium.carrierReady || !solarium.appGroups.isEmpty
                Image(systemName: routeReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(routeReady ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(solarium.hasAccess ? "Preferences access active" : "Preferences access not established")
                    Text(solarium.appGroups.isEmpty
                         ? "Carrier (hotd0g fallback): \(solarium.carrierStateText)"
                         : "worse_query App Group: \(solarium.appGroups.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !solarium.appGroups.isEmpty && !solarium.carrierReady {
                Text("worse_query is available: no carrier folder is needed for the grants. hotd0g remains the fallback.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let identity = solarium.identityProblem, !identity.isEmpty {
                Text(identity)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Text(solarium.hotd0gStatusText)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            HStack {
                Button {
                    solarium.readPreferences()
                } label: {
                    Label("Read preferences", systemImage: "lock.open")
                }
                .buttonStyle(.borderedProminent)
                .disabled(solarium.isReading || solarium.isWriting)

                Spacer()

                Button {
                    showCarrierPicker = true
                } label: {
                    Label("Carrier folder…", systemImage: "folder")
                }
            }

            if solarium.isReading || solarium.isWriting {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(solarium.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !solarium.statusText.isEmpty {
                Text(solarium.statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(solarium.targetStatusLines, id: \.self) { line in
                Text(line)
                    .font(.caption2.monospaced())
                    .foregroundStyle(line.contains("FAILED") || line.contains("NOT VERIFIED") ? .red : .secondary)
                    .textSelection(.enabled)
            }

            if !solarium.hasAccess && !solarium.isReading {
                Text("This tab does not use AirLift. It tries worse_query first when the app has an App Group entitlement (normal in LiveContainer/AltStore/SideStore), then falls back to hotd0g with a FileProvider carrier. Grants cover /private/var/mobile/Library and, when reachable, /private/var/Managed Preferences/mobile.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var primarySection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { solarium.isPrimaryEnabled() },
                set: { solarium.setPrimaryEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Disable Liquid Glass (Solarium)")
                    Text("Sets com.apple.SwiftUI.DisableSolarium and SolariumForceFallback in /var/Managed Preferences/mobile/.GlobalPreferences.plist and the mobile Library Preferences copy.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!solarium.hasAccess)
        } header: {
            Text("Liquid Glass")
        } footer: {
            Text("Remastered 1.3.0 keeps v1.2.0's working Solarium path (mobile Library .GlobalPreferences.plist via hotd0g) and also writes /var/Managed Preferences/mobile/.GlobalPreferences.plist when a grant is available (worse_query or hotd0g). Apply succeeds when either copy is written and verified; respring SpringBoard to apply.")
        }
    }

    private var borderSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { solarium.isBorderCleanupEnabled() },
                set: { solarium.setBorderCleanupEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove remaining borders (CC, folders, icons)")
                    Text("One tap sets every border / rim switch below and zeroes the UIKit floating-content border and specular opacities.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!solarium.hasAccess)

            ForEach(SolariumManager.toggles.filter { $0.category == .borders }) { spec in
                Toggle(isOn: Binding(
                    get: { solarium.pending[spec.id] ?? false },
                    set: { solarium.setToggle(id: spec.id, enabled: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spec.title)
                        Text(spec.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!solarium.hasAccess)
            }
        } header: {
            Text("Border cleanup (remastered)")
        } footer: {
            Text("Keys verified against iOS 27 SpringBoardFoundation/UIKitCore: SBDisableFolderSpecular (folder borders), SBUseFlatIconsEverywhere (icon borders), SBDisableSpecularEverywhere + SBDisableSpecularEverywhereUsingLSSAssertion (CC/folder/icon rims), SBDisableDockSpecular, SBDisableWidgetSpecular, SBExcludeAllClearGlassShadows, SBDisallowGlassButtons, and UISolariumFloatingContentViewUnfocusedBorderOpacity / UISolariumFloatingContentViewSpecularHighlightOpacity = 0.0. UIKit reads the two numeric keys from the mobile preferences domain.")
        }
    }

    private var advancedSection: some View {
        Section("Optional keys") {
            ForEach(SolariumManager.toggles.filter { $0.category == .optional }) { spec in
                Toggle(isOn: Binding(
                    get: { solarium.pending[spec.id] ?? false },
                    set: { solarium.setToggle(id: spec.id, enabled: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(spec.title)
                        Text(spec.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!solarium.hasAccess)
            }
        }
    }

    private var applySection: some View {
        Section {
            Button {
                solarium.applyPending()
            } label: {
                Label("Apply to .GlobalPreferences.plist", systemImage: "square.and.arrow.down.on.square")
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                !solarium.hasAccess || solarium.isReading || solarium.isWriting ||
                !solarium.hasPendingChanges()
            )

            if let errorText = solarium.errorText, !errorText.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            if let backup = solarium.lastBackupName, !backup.isEmpty {
                Text("Backup: \(backup)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Text("Current on-disk values: \(onDiskSummary)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } header: {
            Text("Apply")
        } footer: {
            Text("After a successful Apply, respring SpringBoard — on the v1.2.0 path the Solarium switches take effect after a respring. If the UI does not refresh, force-restart: Volume Up, Volume Down, hold Side button until the Apple logo. Then open Solarium → Read preferences to confirm the keys persisted. If one domain reports FAILED, the other may still have applied; the status lines show which copy verified.")
        }
    }

    private var notesSection: some View {
        Section("Setup / troubleshooting") {
            Text("1. LiveContainer / App Group builds: worse_query needs only the App Group entitlement from your signing profile — no carrier folder. The app shows worse_query App Group above when present. The Photos traversal through hotd0g is the fallback and needs a carrier (pick a folder under On My iPhone with Carrier folder…, or have iCloud Drive initialized).")
            Text("2. If both routes fail: worse_query refused every App Group candidate and hotd0g reported XPC 4097/EPERM or no carrier. Reboot the iPhone; if the App Group list is empty, re-sign with a profile that grants an App Group (AltStore Classic / SideStore / LiveContainer).")
            Text("3. Remastered 1.3.0 order: enable the main Solarium switch first, then Border cleanup if any rims remain. Respring after Apply; some surfaces need a SpringBoard refresh or full restart to drop cached material recipes.")
            Text("4. Toggle the switches off and Apply to write explicit false values / remove the numeric opacity keys. Pre-write copies stay in Documents/FlagLiftBackups. Control Center may still show static layout glitches after disabling Solarium; those are a known iOS 27 bug, not a missing key.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var onDiskSummary: String {
        let on = SolariumManager.toggles.filter { solarium.loadedValues[$0.id] == true }
        if on.isEmpty { return "all known switches off" }
        return on.map(\.id).joined(separator: ", ")
    }
}
