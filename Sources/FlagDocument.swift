import Foundation
import CoreFoundation

enum FlagDocumentError: LocalizedError {
    case notADictionary
    case invalidXML(String)
    case badField(String)
    case serialization(String)

    var errorDescription: String? {
        switch self {
        case .notADictionary:
            return "The property list root is not a dictionary."
        case let .invalidXML(message):
            return "Invalid XML plist: \(message)"
        case let .badField(message):
            return message
        case let .serialization(message):
            return "Could not serialize plist: \(message)"
        }
    }
}

enum FlagValueKind: String, CaseIterable, Identifiable {
    case boolean = "Bool"
    case enabledDict = "Enabled dict"
    case string = "String"
    case integer = "Integer"

    var id: String { rawValue }
}

struct FlagRow: Identifiable, Hashable {
    let id: String
    let domain: String
    let key: String
    let kind: String
    let enabled: Bool?
    let summary: String
    let isToggleable: Bool
}

struct FlagDocument {
    var root: [String: Any]
    var preferredFormat: PropertyListSerialization.PropertyListFormat

    init(root: [String: Any] = [:], preferredFormat: PropertyListSerialization.PropertyListFormat = .xml) {
        self.root = root
        self.preferredFormat = preferredFormat
    }

    init(data: Data) throws {
        guard !data.isEmpty else {
            throw FlagDocumentError.invalidXML("file is empty")
        }
        var format = PropertyListSerialization.PropertyListFormat.xml
        do {
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
            guard let dict = object as? [String: Any] else {
                throw FlagDocumentError.notADictionary
            }
            self.root = dict
            switch format {
            case .binary:
                self.preferredFormat = .binary
            default:
                self.preferredFormat = .xml
            }
        } catch let error as FlagDocumentError {
            throw error
        } catch {
            throw FlagDocumentError.invalidXML(error.localizedDescription)
        }
    }

    init(xml: String) throws {
        guard let data = xml.data(using: .utf8) else {
            throw FlagDocumentError.invalidXML("not UTF-8")
        }
        var format = PropertyListSerialization.PropertyListFormat.xml
        do {
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
            guard let dict = object as? [String: Any] else {
                throw FlagDocumentError.notADictionary
            }
            self.root = dict
            self.preferredFormat = .xml
        } catch let error as FlagDocumentError {
            throw error
        } catch {
            throw FlagDocumentError.invalidXML(error.localizedDescription)
        }
    }

    // MARK: - Reading rows

    private static func booleanFrom(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if type(of: value) == Bool.self, let bool = value as? Bool {
            return bool
        }
        return nil
    }

    private static func kindName(_ value: Any?) -> String {
        guard let value else { return "nil" }
        if value is String { return "String" }
        if value is [String: Any] { return "Dictionary" }
        if value is [Any] { return "Array" }
        if value is Data { return "Data" }
        if value is Date { return "Date" }
        if let number = value as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? "Bool" : "Number"
        }
        return String(describing: type(of: value))
    }

    private static func summary(_ value: Any?) -> String {
        guard let value else { return "nil" }
        if let string = value as? String {
            let clipped = string.count > 80 ? String(string.prefix(80)) + "…" : string
            return "\"\(clipped)\""
        }
        if let bool = booleanFrom(value) {
            return bool ? "true" : "false"
        }
        let text = String(describing: value)
        return text.count > 100 ? String(text.prefix(100)) + "…" : text
    }

    var domainCount: Int {
        root.keys.filter { root[$0] is [String: Any] }.count
    }

    var totalKeyCount: Int {
        root.values.reduce(0) { partial, value in
            partial + ((value as? [String: Any])?.count ?? 0)
        }
    }

    func rows() -> [FlagRow] {
        var result: [FlagRow] = []

        for domain in root.keys.sorted() {
            guard let domainDict = root[domain] as? [String: Any] else {
                let value = root[domain]
                result.append(FlagRow(
                    id: "\(domain)\u{1F}",
                    domain: "—",
                    key: domain,
                    kind: Self.kindName(value),
                    enabled: Self.booleanFrom(value),
                    summary: Self.summary(value),
                    isToggleable: false
                ))
                continue
            }

            for key in domainDict.keys.sorted() {
                let value = domainDict[key]
                let rowID = "\(domain)\u{1F}\(key)"

                if let bool = Self.booleanFrom(value) {
                    result.append(FlagRow(
                        id: rowID,
                        domain: domain,
                        key: key,
                        kind: "Bool",
                        enabled: bool,
                        summary: bool ? "true" : "false",
                        isToggleable: true
                    ))
                } else if let dict = value as? [String: Any], let bool = Self.booleanFrom(dict["Enabled"]) {
                    result.append(FlagRow(
                        id: rowID,
                        domain: domain,
                        key: key,
                        kind: "Enabled",
                        enabled: bool,
                        summary: "Enabled: \(bool)",
                        isToggleable: true
                    ))
                } else {
                    result.append(FlagRow(
                        id: rowID,
                        domain: domain,
                        key: key,
                        kind: Self.kindName(value),
                        enabled: nil,
                        summary: Self.summary(value),
                        isToggleable: false
                    ))
                }
            }
        }

        return result
    }

    // MARK: - Editing

    mutating func setEnabled(_ enabled: Bool, for row: FlagRow) {
        guard row.domain != "—" else { return }
        var domainDict = (root[row.domain] as? [String: Any]) ?? [:]
        let current = domainDict[row.key]

        if Self.booleanFrom(current) != nil {
            domainDict[row.key] = enabled
        } else if var dict = current as? [String: Any], Self.booleanFrom(dict["Enabled"]) != nil {
            dict["Enabled"] = enabled
            domainDict[row.key] = dict
        } else {
            return
        }

        root[row.domain] = domainDict
    }

    mutating func upsert(domain: String, key: String, kind: FlagValueKind, valueText: String) throws {
        let domainName = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyName = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domainName.isEmpty else { throw FlagDocumentError.badField("Domain is empty.") }
        guard !keyName.isEmpty else { throw FlagDocumentError.badField("Key is empty.") }
        guard !keyName.contains("/") else { throw FlagDocumentError.badField("Key cannot contain '/'.") }

        var domainDict = (root[domainName] as? [String: Any]) ?? [:]

        switch kind {
        case .boolean:
            guard let bool = Self.parseBool(valueText) else {
                throw FlagDocumentError.badField("Bool value must be true/false, 1/0, yes/no or on/off.")
            }
            domainDict[keyName] = bool

        case .enabledDict:
            guard let bool = Self.parseBool(valueText) else {
                throw FlagDocumentError.badField("Enabled value must be true/false, 1/0, yes/no or on/off.")
            }
            var dict = (domainDict[keyName] as? [String: Any]) ?? [:]
            dict["Enabled"] = bool
            domainDict[keyName] = dict

        case .string:
            domainDict[keyName] = valueText

        case .integer:
            let trimmed = valueText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let number = Int(trimmed) else {
                throw FlagDocumentError.badField("Integer value could not be parsed: \(valueText)")
            }
            domainDict[keyName] = number
        }

        root[domainName] = domainDict
    }

    private static func parseBool(_ text: String) -> Bool? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "on":
            return true
        case "false", "0", "no", "off":
            return false
        default:
            return nil
        }
    }

    // MARK: - Serialization

    func serializedData() throws -> Data {
        let format: PropertyListSerialization.PropertyListFormat
        switch preferredFormat {
        case .binary:
            format = .binary
        default:
            format = .xml
        }
        do {
            return try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
        } catch {
            throw FlagDocumentError.serialization(error.localizedDescription)
        }
    }

    func xmlString() throws -> String {
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
            guard let string = String(data: data, encoding: .utf8) else {
                throw FlagDocumentError.serialization("XML output is not UTF-8")
            }
            return string
        } catch let error as FlagDocumentError {
            throw error
        } catch {
            throw FlagDocumentError.serialization(error.localizedDescription)
        }
    }
}
