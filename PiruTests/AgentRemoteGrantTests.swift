#if os(macOS)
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

            let second = try issued(refresh(bench, first.refreshToken))
            #expect(second.grantID == ref.id)
            #expect(second.accessToken != first.accessToken)
            #expect(second.refreshToken != first.refreshToken)
            #expect(admits(bench, .remote(second.accessToken, resource: Self.resource)))
        }

        private func refresh(_ bench: AgentTestBench, _ token: String) -> AgentRemoteRefresh {
            bench.enforcer.refreshRemote(token, clientID: Self.client.clientID, resource: Self.resource, now: bench.now)
        }

        private func issued(_ outcome: AgentRemoteRefresh) throws -> AgentRemoteTokens {
            guard case let .issued(tokens) = outcome else {
                Issue.record("The refresh was not issued: \(outcome)")
                throw CancellationError()
            }
            return tokens
        }

        @Test
        func `A refresh token used twice ends the grant`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let second = try issued(refresh(bench, first.refreshToken))
            bench.now += AgentRemoteBinding.Lifetime.retryGrace + 1
            #expect(refresh(bench, first.refreshToken) == .replayed(grantID: ref.id))
            #expect(!admits(bench, .remote(second.accessToken, resource: Self.resource)))
            #expect(refresh(bench, second.refreshToken) == .refused)
            #expect(try bench.stores().grants.grants.first { $0.id == ref.id }?.revokedAt != nil)
        }

        @Test
        func `Any earlier refresh token of the family ends the grant, not only the last one`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let second = try issued(refresh(bench, first.refreshToken))
            let third = try issued(refresh(bench, second.refreshToken))
            #expect(admits(bench, .remote(third.accessToken, resource: Self.resource)))
            #expect(refresh(bench, first.refreshToken) == .replayed(grantID: ref.id))
            #expect(!admits(bench, .remote(third.accessToken, resource: Self.resource)))
            #expect(refresh(bench, third.refreshToken) == .refused)
        }

        // MARK: A refresh whose answer was lost

        @Test
        func `The replaced refresh token may be retried within 30 seconds while the new tokens are unused`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let second = try issued(refresh(bench, first.refreshToken))
            bench.now += AgentRemoteBinding.Lifetime.retryGrace
            #expect(refresh(bench, first.refreshToken) == .retry(grantID: ref.id))
            // A retry makes nothing: the pair the client lost still works.
            #expect(admits(bench, .remote(second.accessToken, resource: Self.resource)))
            #expect(try issued(refresh(bench, second.refreshToken)).grantID == ref.id)
        }

        @Test
        func `No retry once the new refresh token was used`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let second = try issued(refresh(bench, first.refreshToken))
            let third = try issued(refresh(bench, second.refreshToken))
            #expect(refresh(bench, first.refreshToken) == .replayed(grantID: ref.id))
            #expect(!admits(bench, .remote(third.accessToken, resource: Self.resource)))
        }

        @Test
        func `No retry once the new access token was used`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let second = try issued(refresh(bench, first.refreshToken))
            bench.now += 1
            #expect(admits(bench, .remote(second.accessToken, resource: Self.resource)))
            #expect(refresh(bench, first.refreshToken) == .replayed(grantID: ref.id))
            #expect(refresh(bench, second.refreshToken) == .refused)
        }

        @Test
        func `No retry after 30 seconds`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let first = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            _ = try issued(refresh(bench, first.refreshToken))
            bench.now += AgentRemoteBinding.Lifetime.retryGrace + 1
            #expect(refresh(bench, first.refreshToken) == .replayed(grantID: ref.id))
        }

        @Test
        func `A forged token naming a family ends that grant, and one naming none is refused`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            #expect(refresh(bench, "piru_rt_AAAAAAAAAAAAAAAAAAAAAA.forged") == .refused)
            #expect(refresh(bench, "piru_rt_short") == .refused)
            #expect(refresh(bench, tokens.accessToken) == .refused)
            #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            let family = try #require(tokens.refreshToken.split(separator: ".").first)
            #expect(refresh(bench, String(family) + ".forged-secret") == .replayed(grantID: ref.id))
            #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
        }

        @Test
        func `A family lasts 90 days however often it is refreshed`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            var tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            for _ in 0 ..< 3 {
                bench.now += 29 * 86_400
                tokens = try issued(refresh(bench, tokens.refreshToken))
            }
            bench.now += 3 * 86_400
            #expect(refresh(bench, tokens.refreshToken) == .refused)
        }

        @Test
        func `A remote grant's token is never replaced in Settings`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let stores = try bench.stores()
            #expect(stores.grants.rotateToken(of: ref.id) == nil)
            let grant = try #require(stores.grants.grants.first { $0.id == ref.id })
            let editor = AgentGrantEditorModel(editing: grant, in: stores, enforcer: bench.enforcer)
            #expect(editor.remoteClientHost == "agent.example.com")
            editor.replaceToken()
            #expect(editor.revealedToken == nil)
            #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            #expect(try issued(refresh(bench, tokens.refreshToken)).grantID == ref.id)
        }

        @Test
        func `Removing a remote grant in Settings ends its refresh token`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let stores = try bench.stores()
            let grant = try #require(stores.grants.grants.first { $0.id == ref.id })
            AgentGrantEditorModel(editing: grant, in: stores, enforcer: bench.enforcer).remove()
            #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            #expect(refresh(bench, tokens.refreshToken) == .refused)
        }

        @Test
        func `A revocation the grants file can't take is held, refused everywhere, and written once it can be`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let folder = bench.folder(for: .real)
            let file = folder.appendingPathComponent("grants.json")
            let manager = FileManager.default
            try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
            try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
            defer {
                try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
                try? manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            }

            #expect(!bench.enforcer.revokeRemote(ref))
            #expect(bench.enforcer.remoteRevocations.contains(ref))
            #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            #expect(refresh(bench, tokens.refreshToken) == .refused)
            #expect(bench.enforcer.issueRemoteTokens(ref, now: bench.now) == nil)

            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            #expect(bench.enforcer.remoteRevocations.isEmpty)
            let reread = AgentGrantStore(folder: folder)
            #expect(reread.grants.first { $0.id == ref.id }?.revokedAt != nil)
        }

        @Test
        func `A revocation made while the files can't be read is held until they can`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            bench.filesAreReadable = false
            #expect(!bench.enforcer.revokeRemote(ref))
            #expect(refresh(bench, tokens.refreshToken) == .refused)
            bench.filesAreReadable = true
            #expect(!admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            #expect(refresh(bench, tokens.refreshToken) == .refused)
            #expect(bench.enforcer.remoteRevocations.isEmpty)
            #expect(AgentGrantStore(folder: bench.folder(for: .real)).grants.first { $0.id == ref.id }?.revokedAt != nil)
        }

        @Test
        func `A refresh from another client, for another endpoint, or after 30 days is refused`() throws {
            let bench = try AgentTestBench()
            let ref = try approve(bench)
            let tokens = try #require(bench.enforcer.issueRemoteTokens(ref, now: bench.now))
            let attempt = { (client: String, resource: String) in
                bench.enforcer.refreshRemote(tokens.refreshToken, clientID: client, resource: resource, now: bench.now)
            }
            #expect(attempt("https://evil.example.com/client.json", Self.resource) == .refused)
            #expect(attempt(Self.client.clientID, "https://other.example.org/mcp") == .refused)
            // A refusal rotates nothing: the token still works for its own client.
            #expect(admits(bench, .remote(tokens.accessToken, resource: Self.resource)))
            bench.now += 30 * 86_400
            #expect(attempt(Self.client.clientID, Self.resource) == .refused)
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
#endif
