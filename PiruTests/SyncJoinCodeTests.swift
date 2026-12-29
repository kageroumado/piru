import CryptoKit
import Foundation
import SwiftData
import Testing
@testable import Piru

private struct Vectors: Decodable {
    struct Code: Decodable {
        let text: String
        let number: Int
        let words: [Int]
        let slot: String
    }

    struct Check: Decodable {
        let oldSigningKey: String
        let oldAgreementKey: String
        let newSigningKey: String
        let newAgreementKey: String
        let oldNonce: String
        let nonce: String
        let transcript: String
        let words: [String]
        let commit: String
        let newMailbox: String
        let oldDevice: UUID
        let oldName: String
        let oldPlatform: String
        let newDevice: UUID
        let newName: String
        let newPlatform: String
        let journal: UUID
        let holdings: SyncJoinHoldings
        let holdingsSeed: String
        let holdingsCommit: String
        let holdingsNonce: String
    }

    let wordListSHA256: String
    let codes: [Code]
    let checks: [Check]

    static func load() throws -> Self {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "Fixtures").appending(path: "join-vectors.json")
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Suite("Sync join: code, slot and check words")
struct SyncJoinCodeTests {
    @Test
    func `The word list is BIP-39 English: 2,048 words, each told apart by its first four letters`() throws {
        let vectors = try Vectors.load()
        #expect(SyncJoinWords.all.count == 2048)
        let file = Data((SyncJoinWords.all.joined(separator: "\n") + "\n").utf8)
        #expect(Data(SHA256.hash(data: file)).hex == vectors.wordListSHA256)
        #expect(Set(SyncJoinWords.all.map { $0.prefix(4) }).count == 2048)
    }

    @Test
    func `Codes spell, parse and give their slot as the pinned vectors say`() throws {
        for vector in try Vectors.load().codes {
            let code = try #require(SyncJoinCode(number: vector.number, words: vector.words))
            #expect(code.text == vector.text)
            #expect(code.slot == vector.slot)
            #expect(code.slot.count == 43)
            #expect(SyncJoinCode(parsing: vector.text) == code)
            #expect(SyncJoinCode(parsing: code.url.absoluteString) == code)
        }
    }

    @Test(arguments: [
        "4 orange tiger lemon", "  4   Orange TIGER lemon ", "4-orange-tiger-lemon", "04 orange tiger lemon",
        "4 orange\ttiger\nlemon", "piru://sync-join?code=4%20orange%20tiger%20lemon",
        "piru://sync-join?profile=A1&code=4%20orange%20tiger%20lemon",
    ])
    func `A typed code may differ in case, spacing and hyphens`(_ input: String) throws {
        let code = try #require(SyncJoinCode(parsing: input))
        #expect(code.text == "4 orange tiger lemon")
    }

    @Test(arguments: [
        "", "4 orange tiger", "4 orange tiger lemon apple", "100 orange tiger lemon", "4.5 orange tiger lemon",
        "+4 orange tiger lemon", "4 orange tiger amber", "orange tiger lemon 4", "piru://pair?code=4%20orange%20tiger%20lemon",
        "piru://sync-join", "٤ orange tiger lemon",
        "piru://sync-join?code=+4%20orange%20tiger%20lemon", "piru://sync-join?code=4+orange+tiger+lemon",
        "piru://sync-join?code=%2B4%20orange%20tiger%20lemon",
    ])
    func `Anything else is not a code`(_ input: String) {
        #expect(SyncJoinCode(parsing: input) == nil)
    }

    @Test
    func `Random codes round-trip through their text and link`() {
        for _ in 0 ..< 200 {
            let code = SyncJoinCode.random()
            #expect(SyncJoinCode(parsing: code.text) == code)
            #expect(SyncJoinCode(parsing: code.url.absoluteString) == code)
        }
    }

    @Test
    func `Check words, commit, mailbox and holdings hashes match the pinned vectors`() throws {
        for vector in try Vectors.load().checks {
            let old = SyncJoinParty(
                device: SyncDeviceID(vector.oldDevice), signingKey: Data(hex: vector.oldSigningKey),
                agreementKey: Data(hex: vector.oldAgreementKey), name: vector.oldName, platform: vector.oldPlatform,
            )
            let new = SyncJoinParty(
                device: SyncDeviceID(vector.newDevice), signingKey: Data(hex: vector.newSigningKey),
                agreementKey: Data(hex: vector.newAgreementKey), name: vector.newName, platform: vector.newPlatform,
            )
            let oldNonce = Data(hex: vector.oldNonce), nonce = Data(hex: vector.nonce)
            let holdingsCommit = Data(hex: vector.holdingsCommit), seed = Data(hex: vector.holdingsSeed)
            let transcript = SyncJoinCheck.transcript(
                old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce, holdingsCommit: holdingsCommit,
            )
            #expect(transcript.hex == vector.transcript)
            #expect(SyncJoinCheck.words(
                old: old, new: new, journal: vector.journal, oldNonce: oldNonce, nonce: nonce, holdingsCommit: holdingsCommit,
            ) == vector.words)
            #expect(SyncJoinMessage.commitment(new, nonce: nonce).hex == vector.commit)
            #expect(new.mailbox == vector.newMailbox)
            #expect(vector.holdings.isWellFormed)
            #expect(SyncJoinHoldings.commitment(seed: seed, holdings: vector.holdings).hex == vector.holdingsCommit)
            #expect(SyncJoinHoldings.nonce(seed: seed, holdings: vector.holdings).hex == vector.holdingsNonce)
        }
    }

    @Test
    func `A sync-join link opens Connect with a Code with the code filled in`() throws {
        let code = try #require(SyncJoinCode(parsing: "42 piano wrist echo"))
        let outcome = try #require(DeepLink.decode(code.url))
        #expect(outcome.sheet == .syncJoin(code: "42 piano wrist echo"))
        #expect(try DeepLink.decode(#require(URL(string: "piru://sync-join?code=nonsense")))?.sheet == .syncJoin(code: nil))
    }

    @Test
    func `A plus in a sync-join link stays a plus, never a space`() throws {
        let plus = try #require(URL(string: "piru://sync-join?code=+42%20piano%20wrist%20echo"))
        #expect(DeepLink.decode(plus)?.sheet == .syncJoin(code: nil))
        let joined = try #require(URL(string: "piru://sync-join?code=42+piano+wrist+echo"))
        #expect(DeepLink.decode(joined)?.sheet == .syncJoin(code: nil))
    }
}
