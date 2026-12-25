import Foundation

/// An answer of the server, read leniently: a missing key or another type gives nil, never a crash.
/// The server sends numbers sometimes as numbers and sometimes as text, and leaves empty fields out.
public enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(data: Data) throws {
        self = try JSONDecoder().decode(JSON.self, from: data)
    }

    public subscript(key: String) -> JSON {
        if case .object(let fields) = self { return fields[key] ?? .null }
        return .null
    }

    public subscript(index: Int) -> JSON {
        if case .array(let items) = self, items.indices.contains(index) { return items[index] }
        return .null
    }

    public var isNull: Bool { self == .null }

    public var array: [JSON] {
        if case .array(let items) = self { return items }
        return []
    }

    public var object: [String: JSON] {
        if case .object(let fields) = self { return fields }
        return [:]
    }

    /// This object with the fields of another one over its own.
    public func merging(_ other: JSON) -> JSON {
        .object(object.merging(other.object) { _, new in new })
    }

    public var bool: Bool {
        if case .bool(let value) = self { return value }
        return false
    }

    public var double: Double? {
        switch self {
        case .number(let value): return value.isFinite ? value : nil
        case .string(let text): return Double(text.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    public var int: Int? {
        guard let value = double, abs(value) < 9e15 else { return nil }
        return Int(value.rounded())
    }

    /// Text; an empty one counts as none.
    public var string: String? {
        if case .string(let text) = self, !text.isEmpty { return text }
        return nil
    }
}

extension JSON: Decodable {
    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let v = try? value.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? value.decode(Double.self) {
            self = .number(v)
        } else if let v = try? value.decode(String.self) {
            self = .string(v)
        } else if let v = try? value.decode([JSON].self) {
            self = .array(v)
        } else {
            self = .object(try value.decode([String: JSON].self))
        }
    }
}

extension JSON: Encodable {
    public func encode(to encoder: Encoder) throws {
        var out = encoder.singleValueContainer()
        switch self {
        case .null: try out.encodeNil()
        case .bool(let value): try out.encode(value)
        case .number(let value):
            // An id has to arrive as 12, not as 12.0.
            if value == value.rounded(), abs(value) < 9e15 { try out.encode(Int(value)) } else { try out.encode(value) }
        case .string(let value): try out.encode(value)
        case .array(let value): try out.encode(value)
        case .object(let value): try out.encode(value)
        }
    }
}
