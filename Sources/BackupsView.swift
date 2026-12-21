import SwiftUI

struct BackupsView: View {
    @EnvironmentObject private var model: FlagLiftModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.backups.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "No backups yet",
                            systemImage: "clock",
                            description: Text("Reading a remote plist stores an original copy here; writing stores a pre-write copy. Files live in Documents/FlagLiftBackups.")
                        )
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    Section("Local backups") {
                        ForEach(model.backups) { item in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.footnote.monospaced())
                                        .lineLimit(2)
                                    Text("\(item.size) bytes · \(item.date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("Load") {
                                    do {
                                        try model.loadBackup(item)
                                        dismiss()
                                    } catch {
                                        model.errorText = error.localizedDescription
                                    }
                                }
                                .buttonStyle(.bordered)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    model.deleteBackup(item)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Backups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Refresh") { model.refreshBackups() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { model.refreshBackups() }
        }
    }
}
