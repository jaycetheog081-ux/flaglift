import SwiftUI

struct LogView: View {
    @EnvironmentObject private var logs: LogCenter

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(logs.lines.isEmpty ? "No logs yet." : logs.lines.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .id("bottom")
                }
                .onChange(of: logs.lines.count) { _, _ in
                    withAnimation {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") {
                        logs.clear()
                    }
                    .disabled(logs.lines.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: logs.lines.joined(separator: "\n")) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
    }
}
