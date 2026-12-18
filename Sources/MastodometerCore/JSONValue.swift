import Foundation

/// Any JSON value. ActivityStreams documents vary too much between servers to
/// decode into fixed structs, so they're decoded into this and read with the
/// accessors below.
public enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
            case .null:
                try container.encodeNil()
            case .bool(let value):
                try container.encode(value)
            case .number(let value):
                try container.encode(value)
            case .string(let value):
                try container.encode(value)
            case .array(let value):
                try container.encode(value)
            case .object(let value):
                try container.encode(value)
        }
    }

    public static func decode(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    public subscript(key: String) -> JSONValue? {
        guard case .object(let object) = self else {
            return nil
        }
        return object[key]
    }

    public var string: String? {
        guard case .string(let value) = self else {
            return nil
        }
        return value
    }

    /// A whole, non-negative number.
    public var count: Int? {
        guard case .number(let value) = self, value >= 0, value <= Double(Int.max), value.rounded() == value else {
            return nil
        }
        return Int(value)
    }

    public var bool: Bool? {
        guard case .bool(let value) = self else {
            return nil
        }
        return value
    }

    /// An array's elements, a single value as one element, or none for null.
    public var list: [JSONValue] {
        switch self {
            case .array(let values):
                values
            case .null:
                []
            default:
                [self]
        }
    }

    /// A link to another object: a string, or an object's `id`, or a Link's `href`.
    public var link: String? {
        switch self {
            case .string(let value):
                value
            case .object:
                self["id"]?.string ?? self["href"]?.string
            default:
                nil
        }
    }
}
