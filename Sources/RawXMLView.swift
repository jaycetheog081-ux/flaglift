import SwiftUI

struct RawXMLView: View {
    @EnvironmentObject private var model: FlagLiftModel
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var errorText: String?
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let errorText, !errorText.isEmpty {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.top, 8)
                }

                TextEditor(text: $text)
                    .font(.system(.caption, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8)
            }
            .navigationTitle("Raw XML — \(model.fileName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        do {
                            try model.applyXML(text)
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if let document = model.document, let xml = try? document.xmlString() {
                    text = xml
                }
            }
        }
    }
}
