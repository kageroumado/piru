import CryptoKit
import Foundation
import Testing
@testable import Piru

struct SyncRelayEndpointTests {
    @Test
    func `Only unambiguous HTTPS origins are allowed`() {
        for invalid in [
            "http://example.org", "https://a@b", "https://a/path", "https://a?b", "https://a#b",
            "https://a:0", "https://a:65536", "https://a:00443", "https://a..b", "https://Kelvin.example",
            "https://a\\b", "https://a%40b", "https://a:443//", "https://example.org ",
        ] {
            #expect(SyncRelayEndpoint(invalid) == nil)
        }
        #expect(SyncRelayEndpoint("https://RELAY.example.org.:443/")?.authority == "relay.example.org")
        #expect(SyncRelayEndpoint("https://relay.example.org:8443")?.authority == "relay.example.org:8443")
    }

    @Test
    func `A bad saved endpoint never falls back to the public relay`() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SyncRelayEndpoint.selected(in: defaults) == SyncRelayTransport.defaultBaseURL)
        defaults.set("https://example.org", forKey: SyncRelayEndpoint.key)
        #expect(SyncRelayEndpoint.selected(in: defaults)?.host == "example.org")
        defaults.set("http://example.org", forKey: SyncRelayEndpoint.key)
        #expect(SyncRelayEndpoint.selected(in: defaults) == nil)
    }

    @Test
    func `A health reply cannot change the hostname or downgrade authentication`() throws {
        let endpoint = try #require(SyncRelayEndpoint("https://example.org"))
        #expect(endpoint.accepts(Data(#"{"version":1,"auth":[2],"hosts":["example.org"]}"#.utf8)))
        #expect(!endpoint.accepts(Data(#"{"version":1,"auth":[1],"hosts":["example.org"]}"#.utf8)))
        #expect(!endpoint.accepts(Data(#"{"version":1,"auth":[2],"hosts":["elsewhere.org"]}"#.utf8)))
        #expect(!endpoint.accepts(Data()))
    }

    /// piru-relay/wire/testdata/relay-auth-v2-vector.json, inbox request.
    @Test
    func `Request signature binds the destination including its port`() throws {
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(1 ... 32))
        let headers = try RelayRequestSigner(key: key).headers(
            method: "GET", target: "/v1/inbox?wait=25", body: Data(), time: 1_765_000_001,
            nonce: Data(160 ... 175), host: "relay.example.org:8443",
        )
        #expect(headers["Piru-Host"] == "relay.example.org:8443")
        let signed = RelayRequestSigner.signingString(
            method: "GET", target: "/v1/inbox?wait=25", time: 1_765_000_001, nonce: "oKGio6SlpqeoqaqrrK2urw",
            body: Data(), host: "relay.example.org:8443",
        )
        let reference = try #require(Data(base64URLEncoded: "ojqve7wb0_hPOhRPOK1GVoHOBt-Bxh387aFf1dhvUtQTuxze4IEigGTFPJZtIzLGAe34nkRfoNBqPjkhDz4QBQ"))
        let ours = try #require(headers["Piru-Signature"].flatMap(Data.init(base64URLEncoded:)))
        #expect(key.publicKey.isValidSignature(reference, for: signed))
        #expect(key.publicKey.isValidSignature(ours, for: signed))
    }
}
