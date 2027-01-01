import CryptoKit
import Foundation
import Synchronization

/// Record ids bound to the person who created them. A linked person's device may create and
/// write only records whose id carries that person's tag, so no linked writer can claim a record
/// another writer created, and every device can tell who logged a record from its id alone.
///
/// Layout (a version 8 UUID): the first 60 bits are the tag, the leading bits of
/// `SHA-256("glass.kagerou.piru.sync.author.v1\n" ‖ person)`, around the version nibble; the
/// remaining 62 bits beside the variant are random.
nonisolated enum SyncAuthorship {
    private static let context = Data("glass.kagerou.piru.sync.author.v1\n".utf8)

    /// The person's tag: bytes 0–5, the low nibble of byte 6, and byte 7.
    private static func tag(of person: UUID) -> [UInt8] {
        if let tag = tags.withLock({ $0[person] }) { return tag }
        var bytes = context
        withUnsafeBytes(of: person.uuid) { bytes.append(contentsOf: $0) }
        let tag = Array(SHA256.hash(data: bytes).prefix(8))
        tags.withLock { $0[person] = tag }
        return tag
    }

    /// Each person's tag once hashed: a pass asks for the same few people's on every record.
    private static let tags = Mutex<[UUID: [UInt8]]>([:])

    /// A fresh record id bound to `person`. `random` fills the free bits; tests pass a fixed one.
    static func id(for person: UUID, random: UUID = UUID()) -> UUID {
        let tag = tag(of: person)
        var bytes = withUnsafeBytes(of: random.uuid) { Array($0) }
        for index in 0 ..< 6 {
            bytes[index] = tag[index]
        }
        bytes[6] = 0x80 | (tag[6] & 0x0F)
        bytes[7] = tag[7]
        bytes[8] = 0x80 | (bytes[8] & 0x3F)
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15],
        ))
    }

    /// Whether `id` carries `person`'s tag.
    static func isBound(_ id: UUID, to person: UUID) -> Bool {
        let tag = tag(of: person)
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        return bytes[0 ..< 6].elementsEqual(tag[0 ..< 6]) && bytes[6] == 0x80 | (tag[6] & 0x0F)
            && bytes[7] == tag[7] && bytes[8] & 0xC0 == 0x80
    }

    /// Of `people`, the one `id` is bound to.
    static func author(of id: UUID, among people: some Sequence<UUID>) -> UUID? {
        people.first { isBound(id, to: $0) }
    }
}
