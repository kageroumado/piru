import CryptoKit
import Foundation
import Testing
@testable import Piru

/// The worked examples of the public protocol documents (`docs/protocol` in the piru-relay
/// repository), pinned in `Fixtures/protocol-doc-vectors.json`, which is published beside the
/// documents as `vectors/protocol-doc-vectors.json`. Change the two copies together. Each test runs a group of
/// examples through the app's own types, so a client written from the documents is checked
/// against the bytes the app reads and writes.
///
/// The suites of each part are nested here, in `SyncProtocolDocVectorTests+<Part>.swift`, and read the
/// fixture through ``Fixture``.
@Suite("Sync protocol document vectors")
enum SyncProtocolDocVectorTests {
    enum FixtureError: Error {
        case unknown(String)
    }

    enum Fixture {
        /// One member of `Fixtures/protocol-doc-vectors.json`, decoded on its own, so a group that
        /// fails to decode fails only the tests that read it.
        static func group<Group: Decodable>(_ name: String, as _: Group.Type = Group.self) throws -> Group {
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/protocol-doc-vectors.json")
            let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            let member = try #require(fixture?[name], "the fixture has no \(name)")
            return try JSONDecoder().decode(Group.self, from: JSONSerialization.data(withJSONObject: member))
        }
    }
}
