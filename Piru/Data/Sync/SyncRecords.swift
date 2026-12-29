import CryptoKit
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
    let write: @Sendable (Model, any PersistentModel?) -> Bool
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
    /// Constructs a new record from `id` and the incoming creation values, returning `nil` when a
    /// naturally keyed record's incoming values do not match `id`. Models with a random UUID use
    /// the default implementation calling ``makeForSync(id:)``.
    static func makeForSync(id: UUID, values: [String: SyncValue]) -> Self?
    /// Stored SwiftData attribute names excluded from `syncFields` because they carry the record's
    /// identity rather than mutable content. Checked by the attribute-coverage test.
    static var syncIdentityAttributeNames: Set<String> { get }
    /// Stored SwiftData attribute names each device computes from what it holds (a bound, a
    /// running total, an alert latch), so they stay out of `syncFields`: synced, a device's own
    /// recompute after a merge would go out as an edit and its peers would never settle. Checked
    /// by the attribute-coverage test.
    static var syncLocalAttributeNames: Set<String> { get }
    static func fetchForSync(_ ids: [UUID], in context: ModelContext) throws -> [Self]
    static func fetchAllForSync(in context: ModelContext) throws -> [Self]
    /// Records that refer to this one, each with the referring field.
    var syncDependents: [SyncDependent] { get }
}

nonisolated extension SyncRecord {
    static func makeForSync(id: UUID, values _: [String: SyncValue]) -> Self? {
        makeForSync(id: id)
    }

    static var syncIdentityAttributeNames: Set<String> {
        ["id"]
    }

    static var syncLocalAttributeNames: Set<String> {
        []
    }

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
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Value> & Sendable,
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
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Value?> & Sendable,
        encode: @escaping @Sendable (Value) -> SyncValue, decode: @escaping @Sendable (SyncValue) -> Value?,
    ) -> Self {
        make(name, path, encode: { $0.map(encode) ?? .null }, decode: { value in
            if case .null = value { return .some(nil) }
            return decode(value).map { .some($0) }
        })
    }

    static func string(_ name: String, _ path: any ReferenceWritableKeyPath<Model, String> & Sendable) -> Self {
        make(name, path, encode: SyncValue.string, decode: \.stringValue)
    }

    static func string(_ name: String, _ path: any ReferenceWritableKeyPath<Model, String?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.string, decode: \.stringValue)
    }

    static func double(
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Double> & Sendable, min lower: Double? = nil,
    ) -> Self {
        make(name, path, encode: SyncValue.double, decode: { value in
            guard let number = value.doubleValue, lower.map({ number >= $0 }) ?? true else { return nil }
            return number
        })
    }

    static func double(
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Double?> & Sendable, min lower: Double? = nil,
    ) -> Self {
        optional(name, path, encode: SyncValue.double, decode: { value in
            guard let number = value.doubleValue, lower.map({ number >= $0 }) ?? true else { return nil }
            return number
        })
    }

    static func int(
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Int> & Sendable, range: ClosedRange<Int>? = nil,
    ) -> Self {
        make(name, path, encode: { .int(Int64($0)) }, decode: { value in
            guard let number = value.intValue, range?.contains(number) ?? true else { return nil }
            return number
        })
    }

    static func int(
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Int?> & Sendable, range: ClosedRange<Int>? = nil,
    ) -> Self {
        optional(name, path, encode: { .int(Int64($0)) }, decode: { value in
            guard let number = value.intValue, range?.contains(number) ?? true else { return nil }
            return number
        })
    }

    static func bool(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Bool> & Sendable) -> Self {
        make(name, path, encode: SyncValue.bool, decode: \.boolValue)
    }

    static func bool(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Bool?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.bool, decode: \.boolValue)
    }

    static func date(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Date> & Sendable) -> Self {
        make(name, path, encode: SyncValue.date, decode: \.dateValue)
    }

    static func date(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Date?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.date, decode: \.dateValue)
    }

    static func uuid(_ name: String, _ path: any ReferenceWritableKeyPath<Model, UUID> & Sendable) -> Self {
        make(name, path, encode: SyncValue.uuid, decode: \.uuidValue)
    }

    static func uuid(_ name: String, _ path: any ReferenceWritableKeyPath<Model, UUID?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.uuid, decode: \.uuidValue)
    }

    static func data(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Data> & Sendable) -> Self {
        make(name, path, encode: SyncValue.data, decode: \.dataValue)
    }

    static func data(_ name: String, _ path: any ReferenceWritableKeyPath<Model, Data?> & Sendable) -> Self {
        optional(name, path, encode: SyncValue.data, decode: \.dataValue)
    }

    static func strings(_ name: String, _ path: any ReferenceWritableKeyPath<Model, [String]> & Sendable) -> Self {
        make(name, path, encode: SyncValue.strings, decode: \.stringsValue)
    }

    /// A string-backed enum, synced as its raw value. A raw value this build does not know is
    /// left unapplied rather than mapped to some other case.
    static func raw<Value: RawRepresentable<String> & Sendable>(
        _ name: String, _ path: any ReferenceWritableKeyPath<Model, Value> & Sendable,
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

/// Deterministic UUIDs derived from a record type, a natural key and a generation, so singleton and
/// uniquely keyed SwiftData models converge on one row across devices without `@Attribute(.unique)`
/// collisions. A record deleted and made again under the same key takes the next generation
/// (``SyncGenerational``), since a deleted id stays deleted for good.
nonisolated enum SyncDeterministicID {
    private static let domain = "glass.kagerou.piru.sync.id.v1\n"

    static func uuid(type: String, key: String, generation: Int = 0) -> UUID {
        let generated = generation == 0 ? key : "\(key)\u{1F}g\(generation)"
        let digest = Array(SHA256.hash(data: Data("\(domain)\(type)\n\(generated)".utf8)))
        var bytes = (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15],
        )
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }
}

/// A record whose id comes from its content (``SyncDeterministicID``). Making it again under a key
/// whose id was deleted moves it to the next generation, and with it to a new id every device
/// derives alike, so the deletion never removes the new record.
nonisolated protocol SyncGenerational: SyncRecord, AnyObject {
    var syncGeneration: Int { get set }
}
