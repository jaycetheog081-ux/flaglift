import SwiftUI

struct AddFlagView: View {
    @EnvironmentObject private var model: FlagLiftModel
    @Environment(\.dismiss) private var dismiss

    @State private var domain = ""
    @State private var key = ""
    @State private var kind: FlagValueKind = .boolean
    @State private var valueText = "true"
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Flag") {
                    TextField("Domain (e.g. SpringBoard)", text: $domain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Key (e.g. Speakeasy)", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Value kind", selection: $kind) {
                        ForEach(FlagValueKind.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .onChange(of: kind) { _, newValue in
                        switch newValue {
                        case .boolean, .enabledDict:
                            valueText = "true"
                        case .integer:
                            valueText = "1"
                        case .string:
                            valueText = ""
                        }
                    }
                    TextField("Value", text: $valueText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let errorText, !errorText.isEmpty {
                    Section {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Text("Enabled dict writes { \"Enabled\": <bool> } under domain/key and preserves any sibling keys already present. Bool writes the key directly. Everything stays in memory until you tap Write on the main screen.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add Flag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        do {
                            try model.addFlag(domain: domain, key: key, kind: kind, value: valueText)
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                    .disabled(
                        domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }
}
