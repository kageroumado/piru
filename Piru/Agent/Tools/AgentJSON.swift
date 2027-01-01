import Foundation

/// A JSON value: what a tool takes as arguments and returns as structured
/// content. A transport parses a request body into one and serializes a result
/// from one, so nothing in this layer knows a wire format.
nonisolated enum AgentJSON: Hashable, Sendable {
    case null
    case bool(Bool)
    /// A number with no fraction that fits `Int`.
    case integer(Int)
    case number(Double)
    case string(String)
    case array([AgentJSON])
    case object([String: AgentJSON])

    /// The member `key` of an object, or `nil` for any other value.
    subscript(key: String) -> AgentJSON? {
        guard case let .object(members) = self else { return nil }
        return members[key]
    }

    var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }

    var boolValue: Bool? {
        guard case let .bool(value) = self else { return nil }
        return value
    }

    var intValue: Int? {
        guard case let .integer(value) = self else { return nil }
        return value
    }

    var doubleValue: Double? {
        switch self {
        case let .integer(value): Double(value)
        case let .number(value): value
        default: nil
        }
    }

    var arrayValue: [AgentJSON]? {
        guard case let .array(values) = self else { return nil }
        return values
    }

    var objectValue: [String: AgentJSON]? {
        guard case let .object(members) = self else { return nil }
        return members
    }
}

nonisolated extension AgentJSON: Codable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([AgentJSON].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: AgentJSON].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .integer(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(values): try container.encode(values)
        case let .object(members): try container.encode(members)
        }
    }
}

nonisolated extension AgentJSON {
    /// The encoder every tool result goes through: ISO 8601 dates in UTC and
    /// keys in a stable order.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// The decoder every tool's arguments go through. A date is an ISO 8601
    /// string, with or without fractional seconds.
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = AgentJSON.date(fromISO8601: text) else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected an ISO 8601 date and time."),
                )
            }
            return date
        }
        return decoder
    }

    /// A date from an ISO 8601 date-time string that carries a time zone.
    static func date(fromISO8601 text: String) -> Date? {
        (try? Date(text, strategy: .iso8601))
            ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    /// `value` as JSON. A value the encoder refuses (a number that is not
    /// finite) throws rather than reaching an agent malformed.
    static func encoding(_ value: some Encodable) throws -> AgentJSON {
        try makeDecoder().decode(AgentJSON.self, from: makeEncoder().encode(value))
    }

    /// This value decoded as `type`.
    func decoded<Value: Decodable>(as type: Value.Type) throws -> Value {
        try Self.makeDecoder().decode(type, from: Self.makeEncoder().encode(self))
    }

    /// The value as compact JSON text, for a transport's text content block.
    var text: String {
        guard let data = try? Self.makeEncoder().encode(self) else { return "null" }
        return String(bytes: data, encoding: .utf8) ?? "null"
    }

    /// The value parsed from JSON text, or `nil` when the text is not JSON.
    init?(text: String) {
        guard let value = try? Self.makeDecoder().decode(AgentJSON.self, from: Data(text.utf8)) else { return nil }
        self = value
    }
}
