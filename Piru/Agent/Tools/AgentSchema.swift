import Foundation

/// The shape of a tool's arguments or of its result, in the subset of JSON
/// Schema 2020-12 the tools use. One value both renders the schema a client
/// reads (``jsonSchema``) and checks a value against it
/// (``firstViolation(in:)``), so the two cannot disagree.
indirect nonisolated enum AgentSchema: Equatable, Sendable {
    case string(StringRules)
    case integer(ClosedRange<Int>?)
    case number(ClosedRange<Double>?)
    case boolean
    case array(AgentSchema, maxItems: Int?)
    /// An object with exactly these members: `additionalProperties` is false.
    case object([Field])
    /// An object with any keys, every value of one shape.
    case dictionary(AgentSchema)

    struct StringRules: Equatable, Sendable {
        var maxLength: Int?
        var allowed: [String]?
        /// The string is an ISO 8601 date and time with a time zone.
        var isDateTime = false
    }

    struct Field: Equatable, Sendable {
        let name: String
        let schema: AgentSchema
        let isRequired: Bool
        let description: String?

        static func required(_ name: String, _ schema: AgentSchema, _ description: String? = nil) -> Field {
            Field(name: name, schema: schema, isRequired: true, description: description)
        }

        static func optional(_ name: String, _ schema: AgentSchema, _ description: String? = nil) -> Field {
            Field(name: name, schema: schema, isRequired: false, description: description)
        }
    }

    // MARK: Shorthands

    /// Free text of at most `maxLength` characters.
    static func text(_ maxLength: Int) -> AgentSchema {
        .string(StringRules(maxLength: maxLength))
    }

    /// One of `values`.
    static func oneOf(_ values: [String]) -> AgentSchema {
        .string(StringRules(allowed: values))
    }

    static let dateTime = AgentSchema.string(StringRules(maxLength: 40, isDateTime: true))
    /// A string a tool wrote, of any length: for results only.
    static let anyString = AgentSchema.string(StringRules())
    static let anyInteger = AgentSchema.integer(nil)
    static let anyNumber = AgentSchema.number(nil)

    static func list(_ element: AgentSchema, max: Int? = nil) -> AgentSchema {
        .array(element, maxItems: max)
    }

    // MARK: Rendering

    /// The schema as a JSON Schema document.
    var jsonSchema: AgentJSON {
        guard case var .object(members) = node else { return node }
        members["$schema"] = .string("https://json-schema.org/draft/2020-12/schema")
        return .object(members)
    }

    private var node: AgentJSON {
        switch self {
        case let .string(rules):
            var members: [String: AgentJSON] = ["type": .string("string")]
            if let maxLength = rules.maxLength { members["maxLength"] = .integer(maxLength) }
            if let allowed = rules.allowed { members["enum"] = .array(allowed.map(AgentJSON.string)) }
            if rules.isDateTime { members["format"] = .string("date-time") }
            return .object(members)
        case let .integer(range):
            var members: [String: AgentJSON] = ["type": .string("integer")]
            if let range {
                members["minimum"] = .integer(range.lowerBound)
                members["maximum"] = .integer(range.upperBound)
            }
            return .object(members)
        case let .number(range):
            var members: [String: AgentJSON] = ["type": .string("number")]
            if let range {
                members["minimum"] = .number(range.lowerBound)
                members["maximum"] = .number(range.upperBound)
            }
            return .object(members)
        case .boolean:
            return .object(["type": .string("boolean")])
        case let .array(element, maxItems):
            var members: [String: AgentJSON] = ["type": .string("array"), "items": element.node]
            if let maxItems { members["maxItems"] = .integer(maxItems) }
            return .object(members)
        case let .object(fields):
            var properties: [String: AgentJSON] = [:]
            for field in fields {
                guard case var .object(members) = field.schema.node else { continue }
                if let description = field.description { members["description"] = .string(description) }
                properties[field.name] = .object(members)
            }
            return .object([
                "type": .string("object"),
                "properties": .object(properties),
                "required": .array(fields.filter(\.isRequired).map { .string($0.name) }),
                "additionalProperties": .bool(false),
            ])
        case let .dictionary(value):
            return .object(["type": .string("object"), "additionalProperties": value.node])
        }
    }

    // MARK: Checking

    /// The first way `value` breaks this schema, as a sentence naming where,
    /// or `nil` when it fits.
    func firstViolation(in value: AgentJSON, at path: String = "arguments") -> String? {
        switch self {
        case let .string(rules):
            guard case let .string(text) = value else { return "\(path) must be a string." }
            if let maxLength = rules.maxLength, text.count > maxLength {
                return "\(path) must be at most \(maxLength) characters."
            }
            if let allowed = rules.allowed, !allowed.contains(text) {
                return "\(path) must be one of: \(allowed.joined(separator: ", "))."
            }
            if rules.isDateTime, AgentJSON.date(fromISO8601: text) == nil {
                return "\(path) must be an ISO 8601 date and time with a time zone, like 2026-12-25T23:03:00Z."
            }
            return nil
        case let .integer(range):
            guard case let .integer(number) = value else { return "\(path) must be a whole number." }
            if let range, !range.contains(number) {
                return "\(path) must be between \(range.lowerBound) and \(range.upperBound)."
            }
            return nil
        case let .number(range):
            guard let number = value.doubleValue, number.isFinite else { return "\(path) must be a number." }
            if let range, !range.contains(number) {
                return "\(path) must be between \(range.lowerBound) and \(range.upperBound)."
            }
            return nil
        case .boolean:
            guard case .bool = value else { return "\(path) must be true or false." }
            return nil
        case let .array(element, maxItems):
            guard case let .array(items) = value else { return "\(path) must be an array." }
            if let maxItems, items.count > maxItems { return "\(path) must hold at most \(maxItems) items." }
            for (index, item) in items.enumerated() {
                if let problem = element.firstViolation(in: item, at: "\(path)[\(index)]") { return problem }
            }
            return nil
        case let .object(fields):
            guard case let .object(members) = value else { return "\(path) must be an object." }
            let known = Set(fields.map(\.name))
            if let unknown = members.keys.sorted().first(where: { !known.contains($0) }) {
                return "\(path) has an unknown member \"\(String(unknown.prefix(40)))\"."
            }
            for field in fields {
                guard let member = members[field.name] else {
                    if field.isRequired { return "\(path).\(field.name) is required." }
                    continue
                }
                if let problem = field.schema.firstViolation(in: member, at: "\(path).\(field.name)") { return problem }
            }
            return nil
        case let .dictionary(element):
            guard case let .object(members) = value else { return "\(path) must be an object." }
            for key in members.keys.sorted() {
                guard let member = members[key] else { continue }
                if let problem = element.firstViolation(in: member, at: "\(path).\(key)") { return problem }
            }
            return nil
        }
    }
}
