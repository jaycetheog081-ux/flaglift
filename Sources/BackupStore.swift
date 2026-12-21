import Foundation

struct BackupItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let date: Date
    let size: Int

    var id: String { url.path }
}

/// Stores pre-write copies of system preference plists under Documents/HotSlopBackups.
final class BackupStore {
    static let shared = BackupStore()

    let directory: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = docs.appendingPathComponent("HotSlopBackups", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func safeName(_ filename: String) -> String {
        filename.replacingOccurrences(of: "/", with: "_")
    }

    @discardableResult
    func save(data: Data, filename: String, label: String) throws -> URL {
        let name = "\(safeName(filename))-\(label)-\(stamp()).plist"
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Keeps one original copy per remote filename, so a bad write always has a first-class rollback target.
    func saveOriginalIfNeeded(data: Data, filename: String) throws {
        let url = directory.appendingPathComponent("\(safeName(filename))-original.plist")
        if !FileManager.default.fileExists(atPath: url.path) {
            try data.write(to: url, options: .atomic)
        }
    }

    func list() -> [BackupItem] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls
            .filter { $0.pathExtension.lowercased() == "plist" }
            .compactMap { url -> BackupItem? in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let date = values?.contentModificationDate ?? Date.distantPast
                let size = values?.fileSize ?? 0
                return BackupItem(url: url, name: url.lastPathComponent, date: date, size: size)
            }
            .sorted { $0.date > $1.date }
    }

    func load(_ item: BackupItem) throws -> Data {
        try Data(contentsOf: item.url)
    }

    func delete(_ item: BackupItem) throws {
        try FileManager.default.removeItem(at: item.url)
    }
}
