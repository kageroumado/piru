import Foundation
import SwiftData

/// One synced attribute of a model: how to read it as a ``SyncValue`` and write one back. The
/// name is fixed on the wire; renaming the Swift property keeps it.
nonisolated struct SyncField<Model: AnyObject>: Sendable {
    let name: String
    let read: @Sendable (Model) -> SyncValue
    /// Sets the value, or answers `false` when this build cannot hold it (a value of the wrong
    /// kind, or a case a newer build added).
    let write: @Sendable (Model, SyncValue) -> Bool
}

/// A to-one relationship, synced as the target's id.
nonisolated struct SyncReference<Model: AnyObject>: Sendable {
    let name: String
    let targetType: String
    let read: @Sendable (Model) -> UUID?
    /// Sets the target, `nil` for none. Answers `false` when the model is of the wrong type.
    let write: @Sendable (Model, (any PersistentModel)?) -> Bool
}

/// A record that refers to another through `field`.
nonisolated struct SyncDependent {
    let record: any SyncRecord
    let field: String
}

/// A SwiftData model that syncs field by field.
nonisolated protocol SyncRecord: PersistentModel {
    /// The record type's name on the wire, fixed once shipped.
    static var syncType: String { get }
    static var syncFields: [SyncField<Self>] { get }
    static var syncReferences: [SyncReference<Self>] { get }
    /// The stable id every device knows the record by.
    var syncID: UUID { get }
    /// An empty record with this id, for the merged fields to fill.
    static func makeForSync(id: UUID) -> Self
    static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [Self]
    static func fetchAllForSync(in context: ModelContext) throws -> [Self]
    /// Records that refer to this one, each with the referring field.
    var syncDependents: [SyncDependent] { get }
}

nonisolated extension SyncRecord {
    var syncDependents: [SyncDependent] {
        []
    }

    var syncKey: SyncRecordKey {
        SyncRecordKey(type: Self.syncType, id: syncID)
    }

    /// Every synced field's current value, references included.
    var syncValues: [String: SyncValue] {
        var values: [String: SyncValue] = [:]
        for field in Self.syncFields {
            values[field.name] = field.read(self)
        }
        for reference in Self.syncReferences {
            values[reference.name] = reference.read(self).map(SyncValue.uuid) ?? .null
        }
        return values
    }
}

// MARK: - Field kinds

nonisolated extension SyncField {
    private static func make<Value>(
        _ name: String, _ path: ReferenceWritableKeyPath<Model, Value> & Sendable,
        encode: @escaping @Sendable (Value) -> SyncValue, decode: @escaping @Sendable (SyncValue) -> Value?,
    ) -> Self {
        Self(name: name, read: { encode($0[keyPath: path]) }, write: { model, value in
            guard let decoded = decode(value) else { return false }
            model[keyPath: path] = decoded
            return true
        })
    }

    /// An optional property: `.null` is `nil`, anything else decodes through `decode`.
    private static func optional<Value>(
        _ name: String, _ path: ReferenceWritableKeyPath<Model, Value?> & Sendable,
        encode: @escaping @Sendable (Value) -> SyncValue, decode: @escaping @Sendable (SyncValue) -> Value?,
    ) -> Self {
        make(name, path, encode: { $0.map(encode) ?? .null }, decode: { value in
            if case .null = value { return .some(nil) }
            return decode(value).map { .some($0) }
        })
    }

    static func string(_ name: String, _ path: ReferenceWritableKeyPath<Model, String> & Sendable) -> Self {
        make(name, path, encode: SyncValue.string, decode: \.stringValue)
    }

    static func string(_ name: String, _ path: ReferenceWritableKeyPath<Model, String?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.string, decode: \.stringValue)
    }

    static func double(_ name: String, _ path: ReferenceWritableKeyPath<Model, Double> & Sendable) -> Self {
        make(name, path, encode: SyncValue.double, decode: \.doubleValue)
    }

    static func double(_ name: String, _ path: ReferenceWritableKeyPath<Model, Double?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.double, decode: \.doubleValue)
    }

    static func int(
        _ name: String, _ path: ReferenceWritableKeyPath<Model, Int?> & Sendable, range: ClosedRange<Int>? = nil,
    ) -> Self {
        optional(name, path, encode: { .int(Int64($0)) }, decode: { value in
            guard let number = value.intValue, range?.contains(number) ?? true else { return nil }
            return number
        })
    }

    static func bool(_ name: String, _ path: ReferenceWritableKeyPath<Model, Bool> & Sendable) -> Self {
        make(name, path, encode: SyncValue.bool, decode: \.boolValue)
    }

    static func bool(_ name: String, _ path: ReferenceWritableKeyPath<Model, Bool?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.bool, decode: \.boolValue)
    }

    static func date(_ name: String, _ path: ReferenceWritableKeyPath<Model, Date> & Sendable) -> Self {
        make(name, path, encode: SyncValue.date, decode: \.dateValue)
    }

    static func date(_ name: String, _ path: ReferenceWritableKeyPath<Model, Date?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.date, decode: \.dateValue)
    }

    static func uuid(_ name: String, _ path: ReferenceWritableKeyPath<Model, UUID?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.uuid, decode: \.uuidValue)
    }

    static func data(_ name: String, _ path: ReferenceWritableKeyPath<Model, Data> & Sendable) -> Self {
        make(name, path, encode: SyncValue.data, decode: \.dataValue)
    }

    static func strings(_ name: String, _ path: ReferenceWritableKeyPath<Model, [String]> & Sendable) -> Self {
        make(name, path, encode: SyncValue.strings, decode: \.stringsValue)
    }

    /// A string-backed enum, synced as its raw value. A raw value this build does not know is
    /// left unapplied rather than mapped to some other case.
    static func raw<Value: RawRepresentable<String> & Sendable>(
        _ name: String, _ path: ReferenceWritableKeyPath<Model, Value> & Sendable,
    ) -> Self {
        make(name, path, encode: { .string($0.rawValue) }, decode: { $0.stringValue.flatMap(Value.init(rawValue:)) })
    }
}

nonisolated extension SyncValue {
    var stringValue: String? {
        if case let .string(value) = self { value } else { nil }
    }

    /// A finite number whose rounded value fits in an integer. Journal readouts round heart
    /// rates and amounts to `Int`, so representability is part of the storage contract.
    var doubleValue: Double? {
        if case let .double(value) = self, Int(exactly: value.rounded()) != nil { value } else { nil }
    }

    var intValue: Int? {
        if case let .int(value) = self { Int(exactly: value) } else { nil }
    }

    var boolValue: Bool? {
        if case let .bool(value) = self { value } else { nil }
    }

    /// A date between `distantPast` and `distantFuture`. Anything else (NaN included) is held
    /// back as a value this build cannot hold: the app turns dose times into integers, which
    /// traps past that range.
    var dateValue: Date? {
        if case let .date(value) = self, (Date.distantPast ... Date.distantFuture).contains(value) { value } else { nil }
    }

    var uuidValue: UUID? {
        if case let .uuid(value) = self { value } else { nil }
    }

    var dataValue: Data? {
        if case let .data(value) = self { value } else { nil }
    }

    var stringsValue: [String]? {
        if case let .strings(value) = self { value } else { nil }
    }
}
