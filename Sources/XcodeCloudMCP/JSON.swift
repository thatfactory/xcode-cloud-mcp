import Foundation

/// JSON:API attributes are open-ended, particularly workflow start conditions.
/// Preserve missing keys separately from explicit nulls in PATCH bodies.
enum JSON: Sendable, Equatable, Codable, ExpressibleByStringLiteral, ExpressibleByDictionaryLiteral,
    ExpressibleByArrayLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral
{
    case array([JSON])
    case bool(Bool)
    case decimal(Double)
    case int(Int)
    case null
    case object([String: JSON])
    case string(String)

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(uniqueKeysWithValues: elements)) }

    init(from decoder: any Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let value = try? single.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? single.decode(Int.self) {
            self = .int(value)
        } else if let value = try? single.decode(Double.self) {
            self = .decimal(value)
        } else if let value = try? single.decode(String.self) {
            self = .string(value)
        } else if let value = try? single.decode([JSON].self) {
            self = .array(value)
        } else {
            self = .object(try single.decode([String: JSON].self))
        }
    }

    /// Emits the original JSON representation without enum case wrappers.
    func encode(to encoder: any Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .array(let array): try single.encode(array)
        case .bool(let flag): try single.encode(flag)
        case .decimal(let number): try single.encode(number)
        case .int(let number): try single.encode(number)
        case .null: try single.encodeNil()
        case .object(let object): try single.encode(object)
        case .string(let text): try single.encode(text)
        }
    }

    var text: String? {
        if case .string(let value) = self { return value }
        return nil
    }
    var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .decimal(let value): value
        default: nil
        }
    }
    var fields: [String: JSON] {
        if case .object(let fields) = self { return fields }
        return [:]
    }
    var items: [JSON] {
        if case .array(let values) = self { return values }
        return []
    }
    subscript(key: String) -> JSON {
        get { fields[key] ?? .null }
        set {
            var changed = fields
            changed[key] = newValue
            self = .object(changed)
        }
    }
    /// Projects known fields and optionally supplies null for missing keys.
    func selecting(_ keys: [String], includeMissing: Bool = false) -> JSON {
        var selected: [String: JSON] = [:]
        for key in keys { selected[key] = includeMissing ? self[key] : fields[key] }
        return .object(selected)
    }
    /// Overlays response fields, retaining explicit null values.
    func merging(_ extra: JSON) -> JSON {
        .object(fields.merging(extra.fields) { _, value in value })
    }
    /// Reads a JSON:API relationship's linkage rather than included attributes.
    func relationship(_ name: String) -> JSON { self["relationships"][name]["data"] }
    /// Accepts a single safe resource path segment or the expected Xcode Cloud URI.
    func identifier(_ prefix: String = "") throws -> String {
        guard var value = text else { throw Failure("Expected a resource identifier.") }
        let scheme = "xcode-cloud://\(prefix)/"
        if !prefix.isEmpty && value.hasPrefix(scheme) { value.removeFirst(scheme.count) }
        guard !value.isEmpty, value.utf8.count <= 512, value != ".", value != "..",
            value.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    || [45, 46, 95, 126].contains($0)
            })
        else { throw Failure("Provide an exact resource identifier.") }
        return value
    }
}
