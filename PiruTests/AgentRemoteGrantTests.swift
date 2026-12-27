import Foundation
import Testing
@testable import Piru

/// Remote grants in the real pipeline: tokens bound to one endpoint and one
/// grant, short-lived access, refresh tokens used once, and only hashes kept.
@MainActor
@Suite("Agent remote grants")
struct AgentRemoteGrantTests {
    private static let resource = "https://piru.example.org/mcp"
    private static let client = AgentRemoteClient(
        clientID: "https://agent.example.com/client.json", clientName: "Example Agent",
        redirectURI: "https://agent.example.com/callback", resource: resource,
    )

    private func approve(_ bench: AgentTestBench, scopes: Set<AgentScope> = [.reference]) throws -> AgentRemoteGrantRef {
        let draft = AgentGrantDraft(name: "Example Agent", scopes: scopes)
        return try #require(bench.enforcer.approveRemote(draft, client: Self.client, now: bench.now))
    }

    private func admits(_ bench: AgentTestBench, _ caller: AgentCaller) -> Bool {
        bench.enforcer.refusal(for: caller) == nil
    }

    @Test
    func `An approved grant answers nothing until its tokens are issued`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let grant = try #require(try bench.stores().grants.grants.first { $0.id == ref.id })
        #expect(grant.remote?.client == Self.client)
        #expect(grant.remote?.accessExpiresAt == bench.now)
        #expect(bench.enforcer.refreshRemote("piru_rt_guess", clientID: Self.client.clientID, resource: Self.resource, now: bench.now) == .refused)
    }

    @Test
    func `An access token answers only at the endpoint it was issued for`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        #expect(tokens.scopes == [.reference])
        #expect(tokens.expiresIn == 3_600)
        #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        // The socket and the loopback port are another audience.
        #expect(!admits(bench, .token(tokens.accessToken)))
        #expect(!admits(bench, .remote(tokens.accessToken, resource: "https://other.example.org/mcp")))
        #expect(!admits(bench, .remote(tokens.accessToken, resource: "https://piru.example.org/")))
        // The refresh token is no access token.
        #expect(!admits(bench, .remote(tokens.refreshToken, resource: Self.resource)))
    }

    @Test
    func `A grant made in Settings is refused at the public endpoint`() throws {
        let bench = try AgentTestBench()
        let token = try bench.grant([.reference]).token
        #expect(admits(bench, .token(token)))
        #expect(!admits(bench, .remote(token, resource: Self.resource)))
    }

    @Test
    func `An access token stops after an hour, and a refresh replaces both tokens`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        bench.now += 3_599
        #expect(admits(bench, .remote(first.accessToken, resource: Self.resource)))
        bench.now += 1
        #expect(!admits(bench, .remote(first.accessToken, resource: Self.resource)))

        let refreshed = bench.enforcer.refreshRemote(first.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now)
        guard case let .issued(second) = refreshed else {
            Issue.record("The refresh was refused: \(refreshed)")
            return
        }
        #expect(second.grantID == ref.id)
        #expect(second.accessToken != first.accessToken)
        #expect(second.refreshToken != first.refreshToken)
        #expect(admits(bench, .remote(second.accessToken, resource: Self.resource)))
    }

    @Test
    func `A refresh token used twice ends the grant`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        guard case let .issued(second) = bench.enforcer.refreshRemote(
            first.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now,
        ) else {
            Issue.record("The first refresh was refused")
            return
        }
        let replay = bench.enforcer.refreshRemote(first.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now)
        #expect(replay == .replayed(grantID: ref.id))
        #expect(!admits(bench, .remote(second.accessToken, resource: Self.resource)))
        #expect(bench.enforcer.refreshRemote(second.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now) == .refused)
        #expect(try bench.stores().grants.grants.first { $0.id == ref.id }?.revokedAt != nil)
    }

    @Test
    func `A refresh from another client, for another endpoint, or after 30 days is refused`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        let refresh = { (client: String, resource: String) in
            bench.enforcer.refreshRemote(tokens.refreshToken, clientID: client, resource: resource, now: bench.now)
        }
        #expect(refresh("https://evil.example.com/client.json", Self.resource) == .refused)
        #expect(refresh(Self.client.clientID, "https://other.example.org/mcp") == .refused)
        // A refusal rotates nothing: the token still works for its own client.
        #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        bench.now += 30 * 86_400
        #expect(refresh(Self.client.clientID, Self.resource) == .refused)
    }

    @Test
    func `Revoking the grant in Piru ends its tokens and its refresh`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        bench.enforcer.revoke(ref.id)
        #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        #expect(bench.enforcer.refreshRemote(tokens.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now) == .refused)
        #expect(bench.enforcer.issueRemoteTokens(ref, now: bench.now) == nil)
    }

    @Test
    func `A code that lapses takes its unused grant with it, and a replayed code revokes it`() throws {
        let bench = try AgentTestBench()
        let lapsed = try approve(bench)
        bench.enforcer.discardRemote(lapsed)
        #expect(try bench.stores().grants.grants.isEmpty)

        let replayed = try approve(bench)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(replayed, now: bench.now))
        bench.enforcer.revokeRemote(replayed)
        #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
    }

    @Test
    func `The grants file holds hashes and no token`() throws {
        let bench = try AgentTestBench()
        let ref = try approve(bench)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        let file = bench.folder(for: .real).appendingPathComponent("grants.json")
        let text = try #require(String(bytes: Data(contentsOf: file), encoding: .utf8))
        #expect(text.contains("refreshTokenHash"))
        #expect(!text.contains(tokens.accessToken))
        #expect(!text.contains(tokens.refreshToken))
        #expect(!text.contains(String(tokens.accessToken.dropFirst(AgentToken.scheme.count))))
    }

    @Test
    func `A remote grant made in the decoy answers only while the decoy shows`() throws {
        let bench = try AgentTestBench()
        bench.lens = .decoy
        let ref = try approve(bench)
        #expect(ref.lens == .decoy)
        let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
        #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        bench.lens = .real
        #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        #expect(bench.enforcer.refreshRemote(tokens.refreshToken, clientID: Self.client.clientID, resource: Self.resource, now: bench.now) == .refused)
    }
}
