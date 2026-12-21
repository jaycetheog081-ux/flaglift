import Foundation
import Combine

/// Global sink for hotd0g/worse_query log lines and app-level notices.
/// C callbacks arrive on arbitrary threads; all mutations are bounced to main.
final class LogCenter: ObservableObject {
    static let shared = LogCenter()

    @Published private(set) var lines: [String] = []

    private let limit = 800
    private init() {}

    func append(_ line: String) {
        let cleaned = line.trimmingCharacters(in: .newlines)
        guard !cleaned.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lines.append(cleaned)
            if self.lines.count > self.limit {
                self.lines.removeFirst(self.lines.count - self.limit)
            }
        }
    }

    func appendLocal(_ line: String) {
        append(line)
    }

    func clear() {
        lines.removeAll()
    }

    var text: String {
        lines.joined(separator: "\n")
    }
}

/// C entry point used by WQSupport.m to forward hotd0g logs into the Log tab.
@_cdecl("hotslop_log")
public func hotslop_log(_ message: UnsafePointer<CChar>?) {
    guard let message else { return }
    LogCenter.shared.append(String(cString: message))
}
