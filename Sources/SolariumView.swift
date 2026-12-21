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
                Image(systemName: solarium.carrierReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(solarium.carrierReady ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(solarium.hasAccess ? "Preferences access active" : "Preferences access not established")
                    Text("Carrier: \(solarium.carrierStateText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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

            if !solarium.hasAccess && !solarium.isReading {
                Text("This tab does not use AirLift. It asks hotd0g (Siri Shortcuts bookmark resolution) for a sandbox extension on /private/var/mobile/Library, then edits Preferences/.GlobalPreferences.plist directly. No App Group entitlement is needed.")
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
                    Text("Sets com.apple.SwiftUI.DisableSolarium and SolariumForceFallback in the mobile global preferences domain.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!solarium.hasAccess)
        } header: {
            Text("Liquid Glass")
        } footer: {
            Text("The Solarium Feature Flags (SwiftUI/Solarium, IconServices/EnhancedGlass, Photos/SolariumGridMagicPocket, etc.) were an iOS 26.0–26.1 method and used bare booleans, not this app's FeatureFlags plist. On iOS 27 the reliable switch is the global preferences pair written here.")
        }
    }

    private var advancedSection: some View {
        Section("Optional keys") {
            ForEach(SolariumManager.toggles.filter { !$0.primary }) { spec in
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
            Text("After a successful Apply, force-restart the iPhone: press Volume Up, press Volume Down, then hold the Side button until the Apple logo. Do not just respring. cfprefsd caches .GlobalPreferences and can flush the old values back if you wait; if the toggles revert, Apply again and force-restart immediately.")
        }
    }

    private var notesSection: some View {
        Section("Setup / troubleshooting") {
            Text("1. hotd0g needs a FileProvider carrier: open Files → On My iPhone, create or pick a folder (or make sure iCloud Drive is initialized), then choose that folder with Carrier folder… above.")
            Text("2. If hotd0g reports XPC 4097 or EPERM: reboot the iPhone; siriactionsd can get stuck. If the identity message names a bundle mismatch, re-sign FlagLift so its application-identifier matches com.flaglift.app.")
            Text("3. Some other Liquid Glass keys are ignored on newer builds. The two main keys on this tab are the ones M7C10/Samae mark most reliable on iOS 27. Expect apps to fall back to older/blur or plain black/white surfaces, not a pixel-perfect iOS 18 theme.")
            Text("4. Toggle the main switch off and Apply to write explicit false values back. The pre-write copy of .GlobalPreferences.plist stays in Documents/FlagLiftBackups.")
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
