import CryptoKit
import Foundation
import Testing
@testable import Piru

/// Bytes that cross between an iPhone and an Android phone, pinned in
/// `Fixtures/sync-interop-vectors.json`. `appleEnvelope` was sealed and signed with CryptoKit,
/// `androidEnvelope` with swift-crypto over BoringSSL on Android, and each payload is the
/// canonical wire form Apple Foundation writes. Android checks the same file with its own crypto
/// and Foundation (`android/tools/sync-vectors.sh`); this suite is the Apple half.
@Suite("Sync interop vectors")
struct SyncInteropVectorTests {
    struct Vectors: Decodable {
        struct Device: Decodable {
            let device: UUID
            let signingKey: Data
            let agreementKey: Data

            func identity() throws -> SyncIdentity {
                try SyncIdentity(
                    device: SyncDeviceID(device),
                    signingKey: .init(rawRepresentation: signingKey),
                    agreementKey: .init(rawRepresentation: agreementKey),
                )
            }
        }

        struct Scan: Decodable {
            let secret: Data
            let transcript: Data
            let hostProof: Data
            let guestProof: Data
        }

        let apple: Device
        let android: Device
        let applePayload: String
        let androidPayload: String
        let appleEnvelope: Data
        let androidEnvelope: Data
        let scan: Scan
    }

    let vectors: Vectors
    let apple: SyncIdentity
    let android: SyncIdentity

    init(file: StaticString = #filePath) throws {
        let url = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().appending(path: "Fixtures/sync-interop-vectors.json")
        vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        apple = try vectors.apple.identity()
        android = try vectors.android.identity()
    }

    /// Opens `envelope` as `recipient`, then its signed batch under `sender`'s key, and answers
    /// the batch's wire bytes.
    private func open(_ envelope: Data, from sender: SyncIdentity, as recipient: SyncIdentity) throws -> Data {
        let opened = try SyncSealedEnvelope.open(envelope, with: recipient) { device in
            device == sender.device ? sender.agreementKey.publicKey : nil
        }
        #expect(opened.sender == sender.device)
        guard case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: opened.payload) else {
            Issue.record("the payload is no batch")
            return Data()
        }
        let verified = try signed.open { $0 == sender.device ? sender.signingKey.publicKey : nil }
        return try verified.batch.encodedPayload()
    }

    @Test
    func `Both payloads are the canonical wire form`() throws {
        for payload in [vectors.applePayload, vectors.androidPayload] {
            let bytes = Data(payload.utf8)
            #expect(try SyncBatch.decodePayload(bytes).encodedPayload() == bytes)
        }
    }

    @Test
    func `What Android sealed and signed opens on Apple`() throws {
        #expect(try open(vectors.androidEnvelope, from: android, as: apple) == Data(vectors.androidPayload.utf8))
    }

    @Test
    func `What Apple sealed and signed opens as the Android device`() throws {
        #expect(try open(vectors.appleEnvelope, from: apple, as: android) == Data(vectors.applePayload.utf8))
    }

    @Test
    func `Neither envelope opens for the device that sealed it`() {
        #expect(throws: SyncSealedEnvelope.OpenError.notForThisDevice) {
            try open(vectors.androidEnvelope, from: android, as: android)
        }
        #expect(throws: SyncSealedEnvelope.OpenError.notForThisDevice) {
            try open(vectors.appleEnvelope, from: apple, as: apple)
        }
    }

    @Test
    func `The scan proofs match the pinned HKDF and HMAC`() {
        let scan = vectors.scan
        #expect(SyncJoinScanProof.proof(.host, transcript: scan.transcript, secret: scan.secret) == scan.hostProof)
        #expect(SyncJoinScanProof.proof(.guest, transcript: scan.transcript, secret: scan.secret) == scan.guestProof)
        #expect(SyncJoinScanProof.verify(scan.guestProof, .guest, transcript: scan.transcript, secret: scan.secret))
    }
}
