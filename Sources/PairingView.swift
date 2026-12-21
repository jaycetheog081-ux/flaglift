import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @EnvironmentObject private var pairing: PairingController
    @EnvironmentObject private var model: FlagLiftModel
    @Environment(\.openURL) private var openURL

    @State private var showImporter = false
    @State private var showDeleteConfirm = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                pairingFileSection
                pairingHostSection
                tunnelSection
                instructionsSection
            }
            .navigationTitle("Pairing")
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.data, .propertyList]
            ) { result in
                switch result {
                case let .success(url):
                    do {
                        try pairing.importPairing(from: url)
                        model.refreshPairingState()
                    } catch {
                        importError = error.localizedDescription
                    }
                case let .failure(error):
                    importError = error.localizedDescription
                }
            }
            .alert(
                "Import failed",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { if !$0 { importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog(
                "Delete pairing file?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    pairing.deletePairingFile()
                    model.refreshPairingState()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes flaglift_pairing.plist and the stored host identity from this app's Documents folder.")
            }
        }
    }

    private var pairingFileSection: some View {
        Section("Pairing file") {
            HStack(spacing: 10) {
                Image(systemName: pairing.hasPairingFile ? "checkmark.seal.fill" : "xmark.seal")
                    .foregroundStyle(pairing.hasPairingFile ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pairing.hasPairingFile ? "Pairing file present" : "No pairing file")
                    Text(pairing.hasPairingFile
                         ? "\(pairing.pairingFileSize) bytes · \(pairing.pairedDeviceName ?? "device")"
                         : "Pair in-app or import a .plist / .mobiledevicepairing file.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button {
                    showImporter = true
                } label: {
                    Label("Import pairing file", systemImage: "square.and.arrow.down")
                }

                Spacer()

                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(!pairing.hasPairingFile)
            }

            if pairing.hasPairingFile {
                Text(PairingController.pairingFilePath())
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var pairingHostSection: some View {
        Section("In-app pairing") {
            if pairing.running {
                VStack(alignment: .leading, spacing: 10) {
                    Text(pairing.statusText)
                        .font(.callout)

                    if let pin = pairing.pairingPIN {
                        HStack {
                            Text("PIN")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(pin)
                                .font(.system(size: 34, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.accentColor.opacity(0.15))
                        )

                        Text("On this iPhone: Settings → Privacy & Security → Developer Mode → Pair with FlagLift, then enter this PIN. Keep FlagLift in the foreground.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    pairing.cancelPairing()
                } label: {
                    Label("Cancel pairing", systemImage: "xmark.circle")
                }
            } else {
                Button {
                    pairing.startPairing()
                } label: {
                    Label("Pair this device", systemImage: "person.badge.key")
                }

                if !pairing.statusText.isEmpty {
                    Text(pairing.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var tunnelSection: some View {
        Section("Tunnel") {
            HStack {
                Text("Target host")
                Spacer()
                TextField("10.7.0.1", text: $model.targetHost)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.numbersAndPunctuation)
                    .frame(maxWidth: 150)
                    .onSubmit { model.refreshNetwork() }
            }

            HStack(spacing: 8) {
                Image(systemName: model.vpnUp ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.vpnUp ? .green : .orange)
                Text(model.vpnUp ? "Tunnel interface up" : "No tunnel interface detected")
                Spacer()
                Text(model.wifiUp ? "Wi-Fi up" : "Wi-Fi down")
                    .foregroundStyle(.secondary)
            }

            Button {
                model.refreshNetwork()
            } label: {
                Label("Refresh network", systemImage: "arrow.clockwise")
            }

            if !model.networkDetail.isEmpty {
                Text(model.networkDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Button {
                if let url = URL(string: "localdevvpn://") {
                    openURL(url)
                }
            } label: {
                Label("Open LocalDevVPN", systemImage: "arrow.up.right.square")
            }

            Text("On-device AirLift dials RSD on port 49152. Start LocalDevVPN or SideStore's WireGuard tunnel first. 127.0.0.1 is rejected by remotepairingdeviced; the Rust core uses the tunnel's host address, default 10.7.0.1.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var instructionsSection: some View {
        Section("How to connect") {
            Text("1. Turn on Developer Mode: Settings → Privacy & Security → Developer Mode, then reboot when prompted.")
            Text("2. Tap Pair this device and approve the PIN in Settings → Privacy & Security → Developer Mode → Pair with FlagLift. Alternatively, import a pairing file produced by AirLift on a Mac.")
            Text("3. Start the loopback VPN tunnel (LocalDevVPN, SideStore's WireGuard, or a compatible tunnel). Wait until the tunnel interface reports up.")
            Text("4. Open the Flags tab, set the remote plist name (Global.plist or Settings.plist), and tap Read. The plist is pulled with AirTraffic, parsed, and backed up under Documents/FlagLiftBackups.")
            Text("5. Edit toggles or raw XML, then tap Write. FlagLift writes through AirTraffic, reads the file back, and compares bytes. Then tap Respring.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
