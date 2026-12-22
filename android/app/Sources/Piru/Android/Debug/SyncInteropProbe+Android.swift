// The sync interop vectors (PiruTests/Fixtures/sync-interop-vectors.json) checked on Android's
// own crypto and Foundation: swift-crypto over BoringSSL, zlib, swift-foundation's JSON. The iOS
// half is PiruTests/SyncInteropVectorTests.swift. A debug build launched with
// `-piruSyncVectors <file in Application Support>` runs it once and writes
// `sync-vectors-result.json` beside the file; android/tools/sync-vectors.sh does all of that.

#if DEBUG
    import Crypto
    import Foundation
    import SkipFuse

    nonisolated enum SyncInteropProbe {
        struct Vectors: Decodable {
            struct Device: Decodable {
                let device: UUID
                let signingKey: Data
                let agreementKey: Data

                var identity: SyncIdentity {
                    get throws {
                        try SyncIdentity(
                            device: SyncDeviceID(device),
                            signingKey: .init(rawRepresentation: signingKey),
                            agreementKey: .init(rawRepresentation: agreementKey),
                        )
                    }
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

        struct Result: Encodable {
            var checks: [String: String] = [:]
            /// An envelope sealed here from the Android identity to the Apple one, around the Android
            /// payload signed here: what the fixture's `androidEnvelope` pins.
            var androidEnvelope: Data?
        }

        static func runIfAsked() {
            let arguments = ProcessInfo.processInfo.androidArguments
            guard let index = arguments.firstIndex(of: "-piruSyncVectors"), arguments.indices.contains(index + 1),
                  let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            else { return }
            let logger = Logger(subsystem: "probe", category: "sync-vectors")
            var result = Result()
            do {
                let vectors = try JSONDecoder().decode(
                    Vectors.self, from: Data(contentsOf: support.appending(path: arguments[index + 1])),
                )
                result = run(vectors)
            } catch {
                result.checks["fixture"] = "FAIL \(error)"
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try? encoder.encode(result).write(to: support.appending(path: "sync-vectors-result.json"))
            for (name, verdict) in result.checks.sorted(by: { $0.key < $1.key }) {
                logger.error("PROBE sync-vectors \(name, privacy: .public): \(verdict, privacy: .public)")
            }
        }

        private static func run(_ vectors: Vectors) -> Result {
            var result = Result()
            func check(_ name: String, _ body: () throws -> Bool) {
                let verdict: String
                do {
                    verdict = try body() ? "ok" : "FAIL"
                } catch {
                    verdict = "FAIL \(error)"
                }
                result.checks[name] = verdict
            }
            guard let apple = try? vectors.apple.identity, let android = try? vectors.android.identity else {
                result.checks["identities"] = "FAIL"
                return result
            }
            let applePayload = Data(vectors.applePayload.utf8)
            let androidPayload = Data(vectors.androidPayload.utf8)

            // swift-foundation re-encodes Apple Foundation's canonical batch byte for byte.
            check("apple payload is canonical here") { try SyncBatch.decodePayload(applePayload).encodedPayload() == applePayload }
            check("android payload is canonical here") {
                try SyncBatch.decodePayload(androidPayload).encodedPayload() == androidPayload
            }

            // What an iPhone sealed and signed opens here.
            check("apple envelope opens") {
                let opened = try SyncSealedEnvelope.open(vectors.appleEnvelope, with: android) { device in
                    device == apple.device ? apple.agreementKey.publicKey : nil
                }
                guard opened.sender == apple.device,
                      case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: opened.payload)
                else { return false }
                let verified = try signed.open { $0 == apple.device ? apple.signingKey.publicKey : nil }
                return try verified.batch.encodedPayload() == applePayload
            }

            check("scan proofs") {
                let scan = vectors.scan
                return SyncJoinScanProof.proof(.host, transcript: scan.transcript, secret: scan.secret) == scan.hostProof
                    && SyncJoinScanProof.proof(.guest, transcript: scan.transcript, secret: scan.secret) == scan.guestProof
                    && SyncJoinScanProof.verify(scan.hostProof, .host, transcript: scan.transcript, secret: scan.secret)
            }

            // Sealed and signed here, for the iPhone to open.
            check("android envelope seals") {
                let signed = try android.codec.seal(SyncBatch.decodePayload(androidPayload))
                let sealed = try SyncSealedEnvelope.seal(signed, from: android, to: [(apple.device, apple.agreementKey.publicKey)])
                result.androidEnvelope = sealed
                let reopened = try SyncSealedEnvelope.open(sealed, with: apple) { _ in android.agreementKey.publicKey }
                return reopened.payload == signed
            }

            // The pinned one, which the iPhone test opens too.
            if !vectors.androidEnvelope.isEmpty {
                check("pinned android envelope opens") {
                    let opened = try SyncSealedEnvelope.open(vectors.androidEnvelope, with: apple) { device in
                        device == android.device ? android.agreementKey.publicKey : nil
                    }
                    guard case let .batch(signed) = try JSONDecoder().decode(SyncEnvelope.self, from: opened.payload) else {
                        return false
                    }
                    let verified = try signed.open { $0 == android.device ? android.signingKey.publicKey : nil }
                    return try verified.batch.encodedPayload() == androidPayload
                }
            }
            return result
        }
    }
#endif
