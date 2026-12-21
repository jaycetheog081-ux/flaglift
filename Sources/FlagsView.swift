import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = FlagLiftModel()
    @StateObject private var solarium = SolariumManager()
    @StateObject private var pairing = PairingController()
    @ObservedObject private var logs = LogCenter.shared

    var body: some View {
        TabView {
            FlagsView()
                .tabItem { Label("Flags", systemImage: "switch.2") }
            SolariumView()
                .tabItem { Label("Solarium", systemImage: "sparkles") }
            PairingView()
                .tabItem { Label("Pairing", systemImage: "link") }
            LogView()
                .tabItem { Label("Log", systemImage: "terminal") }
        }
        .environmentObject(model)
        .environmentObject(solarium)
        .environmentObject(pairing)
        .environmentObject(logs)
        .onAppear {
            model.refreshPairingState()
            model.refreshNetwork()
        }
        .onChange(of: pairing.hasPairingFile) { _, _ in
            model.refreshPairingState()
        }
        .onOpenURL { url in
            do {
                try pairing.importPairing(from: url)
            } catch {
                model.errorText = error.localizedDescription
            }
            model.refreshPairingState()
        }
    }
}

struct FlagsView: View {
    @EnvironmentObject private var model: FlagLiftModel
    @EnvironmentObject private var pairing: PairingController

    @State private var searchText = ""
    @State private var showXML = false
    @State private var showAdd = false
    @State private var showBackups = false
    @State private var showLocalImporter = false

    private var rows: [FlagRow] {
        guard let document = model.document else { return [] }
        let all = document.rows()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.domain.lowercased().contains(query) || $0.key.lowercased().contains(query)
        }
    }

    private var domains: [String] {
        Array(Set(rows.map(\.domain))).sorted()
    }

    var body: some View {
        NavigationStack {
            List {
                deviceSection
                fileSection
                statusSection
                flagsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("FlagLift")
            .searchable(text: $searchText, prompt: "Filter domain or key")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            model.newDocument()
                        } label: {
                            Label("New empty plist", systemImage: "doc.badge.plus")
                        }

                        Button {
                            showLocalImporter = true
                        } label: {
                            Label("Import local plist…", systemImage: "square.and.arrow.down")
                        }

                        Button {
                            showXML = true
                        } label: {
                            Label("Edit raw XML", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        .disabled(model.document == nil)

                        Button {
                            showAdd = true
                        } label: {
                            Label("Add flag", systemImage: "plus")
                        }
                        .disabled(model.document == nil)

                        Button {
                            model.refreshBackups()
                            showBackups = true
                        } label: {
                            Label("Backups (\(model.backups.count))", systemImage: "clock.arrow.circlepath")
                        }

                        Divider()

                        Button {
                            model.respring()
                        } label: {
                            Label("Respring", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(!pairing.hasPairingFile || model.isLoading || model.isWriting || model.isTesting)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showXML) { RawXMLView() }
            .sheet(isPresented: $showAdd) { AddFlagView() }
            .sheet(isPresented: $showBackups) { BackupsView() }
            .fileImporter(
                isPresented: $showLocalImporter,
                allowedContentTypes: [.propertyList, .data]
            ) { result in
                switch result {
                case let .success(url):
                    do {
                        try model.importLocalFile(url: url)
                    } catch {
                        model.errorText = error.localizedDescription
                    }
                case let .failure(error):
                    model.errorText = error.localizedDescription
                }
            }
            .refreshable { model.readFlags() }
        }
    }

    // MARK: - Sections

    private var deviceSection: some View {
        Section("Device") {
            HStack(spacing: 10) {
                Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(pairing.hasPairingFile ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pairing.hasPairingFile ? "Pairing file ready" : "No pairing file")
                    Text(pairing.hasPairingFile
                         ? "\(pairing.pairingFileSize) bytes · \(model.vpnUp ? "tunnel up" : "tunnel down")"
                         : "Pair or import one in the Pairing tab.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Tunnel host")
                Spacer()
                TextField("10.7.0.1", text: $model.targetHost)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 150)
                    .onSubmit { model.refreshNetwork() }
            }

            Button {
                model.refreshNetwork()
            } label: {
                Label("Refresh tunnel status", systemImage: "arrow.clockwise")
            }

            if !model.networkDetail.isEmpty {
                Text(model.networkDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    private var fileSection: some View {
        Section("Remote plist") {
            HStack {
                TextField("Settings.plist", text: $model.fileName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Menu {
                    Button("Settings.plist") { model.fileName = "Settings.plist" }
                    Button("Global.plist") { model.fileName = "Global.plist" }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
            }

            Text("/private/var/preferences/FeatureFlags/\(model.fileName)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            HStack {
                Button {
                    model.readFlags()
                } label: {
                    Label("Read", systemImage: "arrow.down.doc")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading || model.isWriting || model.isTesting || !pairing.hasPairingFile)

                Spacer()

                Button {
                    model.writeFlags()
                } label: {
                    Label("Write", systemImage: "arrow.up.doc")
                }
                .buttonStyle(.bordered)
                .disabled(
                    model.isLoading || model.isWriting || model.isTesting ||
                    model.document == nil || !pairing.hasPairingFile
                )
            }

            HStack {
                Button {
                    model.runCanary()
                } label: {
                    Label("Canary test", systemImage: "checkmark.shield")
                }
                .disabled(model.isLoading || model.isWriting || model.isTesting || !pairing.hasPairingFile)

                Spacer()

                Button {
                    model.respring()
                } label: {
                    Label("Respring", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(model.isLoading || model.isWriting || model.isTesting || !pairing.hasPairingFile)
            }

            if let loaded = model.loadedFileName, loaded != model.fileName {
                Text("In-memory document came from \(loaded); Write will send it to \(model.fileName).")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Text("Read is move-out + read-back + restore and changes the target. If neither Settings.plist nor Global.plist reads, use ⋯ → New empty plist or Import local plist, then Write. Writes are verified only when read-back works.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var statusSection: some View {
        Section {
            if let errorText = model.errorText, !errorText.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                if model.isLoading || model.isWriting || model.isTesting {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(model.statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var flagsSection: some View {
        if let document = model.document {
            if rows.isEmpty {
                Section {
                    Text(searchText.isEmpty ? "This plist has no keys." : "No flags match “\(searchText)”.")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(domains, id: \.self) { domain in
                    let domainRows = rows.filter { $0.domain == domain }
                    Section {
                        ForEach(domainRows) { row in
                            FlagRowView(row: row)
                        }
                    } header: {
                        HStack {
                            Text(domain)
                            Spacer()
                            Text("\(domainRows.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section {
                Text("\(document.domainCount) domains · \(document.totalKeyCount) keys · loaded file: \(model.loadedFileName ?? "—")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ContentUnavailableView(
                    "No flags loaded",
                    systemImage: "switch.2",
                    description: Text("Connect the tunnel, then tap Read to pull \(model.fileName) from the device. If the read channel fails, use ⋯ to create a new plist or import a local plist and Write it.")
                )
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct FlagRowView: View {
    @EnvironmentObject private var model: FlagLiftModel
    let row: FlagRow

    var body: some View {
        if row.isToggleable {
            Toggle(isOn: Binding(
                get: { row.enabled ?? false },
                set: { newValue in model.setEnabled(row: row, enabled: newValue) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.key)
                        .font(.callout.monospaced())
                        .lineLimit(2)
                    Text("\(row.kind) · \(row.domain)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.key)
                        .font(.callout.monospaced())
                        .lineLimit(2)
                    Text(row.kind)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(row.summary)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}
