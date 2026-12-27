#if os(macOS)
    import Foundation
    import Testing
    import UserNotifications
    @testable import Piru

    /// Remote mode's authorization server and site, each step and each refusal,
    /// against a grant issuer and a metadata source of the test's own.
    @MainActor
    @Suite("Agent remote — OAuth")
    struct AgentRemoteOAuthTests {
        static let origin = AgentRemoteOrigin(host: "piru.example.org", port: nil)
        static let clientID = "https://agent.example.com/oauth/client.json"
        static let redirect = "https://agent.example.com/callback"
        static let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        static let challenge = AgentPKCE.challenge(for: verifier)
        static let document = AgentClientMetadata(clientID: clientID, clientName: "Example Agent", redirectURIs: [redirect])

        // MARK: Fixtures

        /// Grants as the enforcer would make them, recorded.
        final class Issuer: AgentRemoteGrantIssuer {
            var approved: [(AgentGrantDraft, AgentRemoteClient)] = []
            var issued: [AgentRemoteGrantRef] = []
            var revoked: [AgentRemoteGrantRef] = []
            var discarded: [AgentRemoteGrantRef] = []
            var refreshes: [String] = []
            var refuseApproval = false
            /// What a refresh of `piru_rt_refresh` answers, in turn; past the
            /// end it is refused.
            var refreshAnswers: [AgentRemoteRefresh] = [
                .issued(AgentRemoteTokens(accessToken: "piru_ag_access2", refreshToken: "piru_rt_refresh2", expiresIn: 3_600, scopes: [.reference], grantID: Bench.grantID)),
            ]

            func approveRemote(_ draft: AgentGrantDraft, client: AgentRemoteClient, now _: Date) -> AgentRemoteGrantRef? {
                guard !refuseApproval else { return nil }
                approved.append((draft, client))
                return AgentRemoteGrantRef(id: UUID(), lens: .real)
            }

            func issueRemoteTokens(_ ref: AgentRemoteGrantRef, now _: Date) -> AgentRemoteTokens? {
                issued.append(ref)
                return AgentRemoteTokens(
                    accessToken: "piru_ag_access", refreshToken: "piru_rt_refresh", expiresIn: 3_600,
                    scopes: [.reference, .active], grantID: ref.id,
                )
            }

            func refreshRemote(_ token: String, clientID _: String, resource _: String, now _: Date) -> AgentRemoteRefresh {
                refreshes.append(token)
                guard token == "piru_rt_refresh", !refreshAnswers.isEmpty else { return .refused }
                return refreshAnswers.removeFirst()
            }

            func revokeRemote(_ ref: AgentRemoteGrantRef) -> Bool {
                revoked.append(ref)
                return true
            }

            func discardRemote(_ ref: AgentRemoteGrantRef) {
                discarded.append(ref)
            }
        }

        final class Bench {
            static let grantID = UUID()
            let issuer = Issuer()
            var now = Date(timeIntervalSince1970: 1_800_000_000)
            var raised = 0
            var document: Result<AgentClientMetadata, AgentClientMetadataFailure> = .success(AgentRemoteOAuthTests.document)
            private(set) var fetched: [String] = []
            /// Runs while the client's metadata is being fetched.
            var duringFetch: (AgentOAuthServer) -> Void = { _ in }
            // The fetch closure names the server, so its type is written out (redundantType would drop it).
            // swiftformat:disable:next redundantType
            private(set) lazy var server: AgentOAuthServer = AgentOAuthServer(
                origin: AgentRemoteOAuthTests.origin, issuer: issuer,
                metadata: { [unowned self] clientID in
                    fetched.append(clientID)
                    duringFetch(self.server)
                    return document
                },
                raiseConsent: { [unowned self] in raised += 1 },
                now: { [unowned self] in now },
            )

            /// A sign-in from the agent, armed first as the person would.
            func authorize(_ query: String = AgentRemoteOAuthTests.query()) async -> HTTPResponse {
                if !server.isArmed(at: now) { server.arm(at: now) }
                return await server.authorize(query: query[...])
            }
        }

        static func query(_ changes: [String: String?] = [:]) -> String {
            var parameters: [String: String?] = [
                "response_type": "code", "client_id": clientID, "redirect_uri": redirect, "state": "xyz",
                "code_challenge": challenge, "code_challenge_method": "S256", "resource": origin.resource,
                "scope": "reference history unknown",
            ]
            for (key, value) in changes {
                parameters[key] = value
            }
            return AgentFormParameters.encode(parameters.compactMap { key, value in value.map { (key, $0) } }.sorted { $0.0 < $1.0 })
        }

        static func cookie(_ response: HTTPResponse) -> String? {
            response.header("Set-Cookie")?.split(separator: ";").first.map(String.init)
        }

        static func waitQuery(_ response: HTTPResponse) -> String? {
            let html = String(bytes: response.body, encoding: .utf8) ?? ""
            guard let start = html.range(of: "url=\(AgentRemotePath.authorizeWait)?")?.upperBound,
                  let end = html[start...].firstIndex(of: "\"")
            else { return nil }
            return String(html[start ..< end])
        }

        static func location(_ response: HTTPResponse) -> [String: String] {
            guard let location = response.header("Location"), let items = URLComponents(string: location)?.queryItems else { return [:] }
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }

        static func json(_ response: HTTPResponse) -> AgentJSON? {
            String(bytes: response.body, encoding: .utf8).flatMap(AgentJSON.init(text:))
        }

        static func form(_ parameters: [(String, String)]) -> Data {
            Data(AgentFormParameters.encode(parameters).utf8)
        }

        static func codeForm(_ code: String, verifier: String = verifier, redirect: String = redirect, client: String = clientID) -> Data {
            form([
                ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirect), ("client_id", client),
                ("code_verifier", verifier), ("resource", origin.resource),
            ])
        }

        /// The verification code a waiting page shows, as `XXXX-XXXX`.
        static func shownCode(_ response: HTTPResponse) -> String? {
            let html = String(bytes: response.body, encoding: .utf8) ?? ""
            guard let start = html.range(of: "<p class=\"code\">")?.upperBound,
                  let end = html[start...].range(of: "</p>")?.lowerBound
            else { return nil }
            return String(html[start ..< end])
        }

        /// The sign-in a waiting page's code picks on the sheet.
        static func pick(_ page: HTTPResponse, on server: AgentOAuthServer) throws -> AgentRemoteConsent {
            guard case let .matched(consent) = try server.check(code: #require(shownCode(page))) else {
                throw PickFailed()
            }
            return consent
        }

        struct PickFailed: Error {}

        /// Start a sign-in, approve it, and return the code the browser is sent.
        func approvedCode(_ bench: Bench) async throws -> String {
            let page = await bench.authorize(Self.query())
            let consent = try Self.pick(page, on: bench.server)
            #expect(bench.server.approve(consent.id, with: AgentGrantDraft(name: consent.clientName, scopes: [.reference])))
            let sent = try bench.server.wait(query: #require(Self.waitQuery(page))[...], cookies: Self.cookie(page))
            return try #require(Self.location(sent)["code"])
        }

        // MARK: The origin

        @Test
        func `The origin is an https name and nothing more`() throws {
            #expect(try AgentRemoteOrigin.parse(" https://Piru.Example.org/ ").get() == Self.origin)
            #expect(try AgentRemoteOrigin.parse("https://piru.example.org:443").get() == Self.origin)
            #expect(try AgentRemoteOrigin.parse("https://piru.example.org:8443").get().value == "https://piru.example.org:8443")
            #expect(AgentRemoteOrigin.parse("http://piru.example.org") == .failure(.notHTTPS))
            #expect(AgentRemoteOrigin.parse("https://piru.example.org/mcp") == .failure(.notAnOrigin))
            #expect(AgentRemoteOrigin.parse("https://piru.example.org?x=1") == .failure(.notAnOrigin))
            #expect(AgentRemoteOrigin.parse("https://me@piru.example.org") == .failure(.notAnOrigin))
            #expect(AgentRemoteOrigin.parse("https://127.0.0.1") == .failure(.notAPublicName))
            #expect(AgentRemoteOrigin.parse("https://localhost") == .failure(.notAPublicName))
            #expect(AgentRemoteOrigin.parse("https://app.localhost") == .failure(.notAPublicName))
            #expect(AgentRemoteOrigin.parse("https://[::1]") != .success(Self.origin))
            #expect(AgentRemoteOrigin.parse("https://piru") == .failure(.notAPublicName))
            #expect(AgentRemoteOrigin.parse("https://-bad.example.org") == .failure(.notAPublicName))
        }

        @Test
        func `Host and Origin must name the public origin`() {
            #expect(Self.origin.matchesHost("piru.example.org"))
            #expect(Self.origin.matchesHost("PIRU.example.org:443"))
            #expect(!Self.origin.matchesHost("127.0.0.1:38472"))
            #expect(!Self.origin.matchesHost("piru.example.org.evil.com"))
            #expect(Self.origin.matchesOrigin("https://piru.example.org"))
            #expect(!Self.origin.matchesOrigin("https://evil.example.com"))
            #expect(!Self.origin.matchesOrigin("null"))
        }

        // MARK: Discovery

        @Test
        func `The metadata documents say what Piru does and where`() {
            let resource = AgentRemoteMetadata.protectedResource(Self.origin)
            #expect(resource["resource"] == .string("https://piru.example.org/mcp"))
            #expect(resource["authorization_servers"] == .array([.string("https://piru.example.org")]))
            #expect(resource["bearer_methods_supported"] == .array([.string("header")]))
            let server = AgentRemoteMetadata.authorizationServer(Self.origin)
            #expect(server["issuer"] == .string("https://piru.example.org"))
            #expect(server["authorization_endpoint"] == .string("https://piru.example.org/oauth/authorize"))
            #expect(server["token_endpoint"] == .string("https://piru.example.org/oauth/token"))
            #expect(server["code_challenge_methods_supported"] == .array([.string("S256")]))
            #expect(server["client_id_metadata_document_supported"] == .bool(true))
            #expect(server["authorization_response_iss_parameter_supported"] == .bool(true))
            #expect(server["token_endpoint_auth_methods_supported"] == .array([.string("none")]))
            #expect(server["registration_endpoint"] == nil)
            let challenge = AgentRemoteMetadata.challenge(Self.origin, invalid: true)
            #expect(challenge.hasPrefix("Bearer error=\"invalid_token\""))
            #expect(challenge.contains("resource_metadata=\"https://piru.example.org/.well-known/oauth-protected-resource/mcp\""))
        }

        // MARK: Parameters

        @Test
        func `Form parameters are read strictly`() throws {
            #expect(try AgentFormParameters.parse("a=1&b=two+words&c=%2F"[...]).get() == ["a": "1", "b": "two words", "c": "/"])
            #expect(AgentFormParameters.parse("a=1&a=2"[...]) == .failure(.repeated("a")))
            #expect(AgentFormParameters.parse("a=%ZZ"[...]) == .failure(.malformed))
            #expect(AgentFormParameters.parse("a=%0A"[...]) == .failure(.malformed))
            #expect(AgentFormParameters.parse("=1"[...]) == .failure(.malformed))
            #expect(AgentFormParameters.parse(Data([0x61, 0x3D, 0xFF])) == .failure(.malformed))
            #expect(AgentFormParameters.parse(String(repeating: "a=1&", count: 40)[...]) == .failure(.tooLarge))
        }

        @Test
        func `PKCE takes S256 only, and its verifier must match`() {
            #expect(Self.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
            #expect(AgentPKCE.verify(Self.verifier, against: Self.challenge))
            #expect(!AgentPKCE.verify(Self.verifier + "x", against: Self.challenge))
            #expect(!AgentPKCE.verify("short", against: AgentPKCE.challenge(for: "short")))
            #expect(!AgentPKCE.isChallenge(Self.verifier + "x"))
        }

        @Test
        func `An authorization request missing a client or redirect is refused on the page`() throws {
            let read = { (changes: [String: String?]) in
                try AgentAuthorization.read(AgentFormParameters.parse(Self.query(changes)[...]).get(), resource: Self.origin.resource)
            }
            for changes: [String: String?] in [
                ["client_id": nil], ["client_id": "http://agent.example.com/c.json"], ["client_id": "https://agent.example.com"],
                ["client_id": "https://agent.example.com/a/../c.json"], ["client_id": "https://agent.example.com/c.json?x=1"],
                ["redirect_uri": nil], ["redirect_uri": "http://agent.example.com/cb"], ["redirect_uri": "myapp://cb"],
                ["redirect_uri": "https://agent.example.com/cb#frag"],
            ] {
                guard case .failure(.page) = try read(changes) else {
                    Issue.record("Not refused on the page: \(changes)")
                    continue
                }
            }
        }

        @Test
        func `Every other defect is an error for the redirect`() throws {
            let cases: [([String: String?], String)] = [
                (["response_type": nil], "invalid_request"),
                (["response_type": "token"], "unsupported_response_type"),
                (["code_challenge_method": nil], "invalid_request"),
                (["code_challenge_method": "plain"], "invalid_request"),
                (["code_challenge": nil], "invalid_request"),
                (["code_challenge": "short"], "invalid_request"),
                (["resource": nil], "invalid_target"),
                (["resource": "https://other.example.org/mcp"], "invalid_target"),
                (["resource": "https://piru.example.org"], "invalid_target"),
                (["request_uri": "https://x.example/r"], "request_not_supported"),
                (["state": String(repeating: "s", count: 1_025)], "invalid_request"),
            ]
            for (changes, code) in cases {
                let parameters = try AgentFormParameters.parse(Self.query(changes)[...]).get()
                guard case let .failure(.redirect(clientID, redirect, _, error)) = AgentAuthorization.read(parameters, resource: Self.origin.resource) else {
                    Issue.record("Not a redirect error: \(changes)")
                    continue
                }
                #expect(clientID == Self.clientID && redirect == Self.redirect)
                #expect(error.code == code, "\(changes)")
            }
            let parameters = try AgentFormParameters.parse(Self.query()[...]).get()
            let request = try AgentAuthorization.read(parameters, resource: Self.origin.resource).get()
            #expect(request.scopes == [.reference, .history])
        }

        @Test
        func `The redirect keeps its own query and adds code, state and iss`() throws {
            let location = AgentAuthorization.success("https://a.example/cb?keep=1", code: "c&d", state: "s t", issuer: "https://piru.example.org")
            let items = try #require(URLComponents(string: location)?.queryItems)
            #expect(items.map(\.name) == ["keep", "code", "state", "iss"])
            #expect(items.map(\.value) == ["1", "c&d", "s t", "https://piru.example.org"])
        }

        // MARK: Client metadata

        @Test
        func `A metadata document must name itself and list its redirects`() throws {
            let parse = { (text: String) in AgentClientMetadata.parse(Data(text.utf8), clientID: Self.clientID) }
            let good = #"{"client_id":"\#(Self.clientID)","client_name":"Example\u0007 Agent","redirect_uris":["\#(Self.redirect)","http://127.0.0.1:3000/cb"]}"#
            #expect(try parse(good).get().clientName == "Example Agent")
            #expect(parse(#"{"client_id":"https://agent.example.com/other.json","client_name":"A","redirect_uris":["https://a.example/cb"]}"#) == .failure(.clientIDMismatch))
            #expect(parse(#"{"client_id":"\#(Self.clientID)/","client_name":"A","redirect_uris":["https://a.example/cb"]}"#) == .failure(.clientIDMismatch))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","client_name":"A","redirect_uris":["https://a.example/cb"],"client_secret":"s"}"#) == .failure(.notPublic))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","client_name":"A","redirect_uris":["https://a.example/cb"],"token_endpoint_auth_method":"private_key_jwt"}"#) == .failure(.notPublic))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","redirect_uris":["https://a.example/cb"]}"#) == .failure(.missing("client_name")))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","client_name":"A"}"#) == .failure(.missing("redirect_uris")))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","client_name":"A","redirect_uris":["javascript:alert(1)"]}"#) == .failure(.invalid("redirect_uris")))
            #expect(parse(#"{"client_id":"\#(Self.clientID)","client_name":"A","redirect_uris":["https://a.example/cb"],"grant_types":["client_credentials"]}"#) == .failure(.invalid("grant_types")))
            #expect(parse("[1]") == .failure(.notJSON))
            #expect(parse(String(repeating: "[", count: 20) + String(repeating: "]", count: 20)) == .failure(.notJSON))
            #expect(Self.document.allows(Self.redirect))
            #expect(!Self.document.allows(Self.redirect + "/"))
        }

        @Test
        func `Only public addresses are fetched from`() {
            for address: [UInt8] in [
                [127, 0, 0, 1],
                [10, 1, 2, 3],
                [172, 16, 0, 1],
                [172, 31, 255, 255],
                [192, 168, 1, 1],
                [169, 254, 169, 254],
                [100, 64, 0, 1],
                [0, 0, 0, 0],
                [224, 0, 0, 1],
                [255, 255, 255, 255],
                [198, 18, 0, 1],
                [192, 0, 2, 1],
            ] {
                #expect(!AgentPublicAddress.isPublic(ipv4: address), "\(address)")
            }
            #expect(AgentPublicAddress.isPublic(ipv4: [93, 184, 216, 34]))
            #expect(AgentPublicAddress.isPublic(ipv4: [172, 32, 0, 1]))
            let mapped: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 127, 0, 0, 1]
            let nat64: [UInt8] = [0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0, 192, 168, 0, 1]
            let loopback: [UInt8] = Array(repeating: 0, count: 15) + [1]
            let unique: [UInt8] = [0xFD] + Array(repeating: 0, count: 15)
            let linkLocal: [UInt8] = [0xFE, 0x80] + Array(repeating: 0, count: 14)
            let documentation: [UInt8] = [0x20, 0x01, 0x0D, 0xB8] + Array(repeating: 0, count: 12)
            for address in [mapped, nat64, loopback, unique, linkLocal, documentation] {
                #expect(!AgentPublicAddress.isPublic(ipv6: address), "\(address)")
            }
            #expect(AgentPublicAddress.isPublic(ipv6: [0x26, 0x06, 0x28, 0x00] + Array(repeating: 0, count: 11) + [1]))
        }

        @Test
        func `A metadata response must be a 200 of JSON within 5 KB`() throws {
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
            #expect(try AgentMetadataResponse.parse(Data((head + "Content-Length: 2\r\n\r\n{}").utf8)).get().body == Data("{}".utf8))
            #expect(try AgentMetadataResponse.parse(Data((head + "Transfer-Encoding: chunked\r\n\r\n1\r\n{\r\n1\r\n}\r\n0\r\n\r\n").utf8)).get().body == Data("{}".utf8))
            #expect(AgentMetadataResponse.parse(Data("HTTP/1.1 302 Found\r\nLocation: http://10.0.0.1/\r\n\r\n".utf8)) == .failure(.status(302)))
            #expect(AgentMetadataResponse.parse(Data("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n{}".utf8)) == .failure(.notJSON))
            #expect(AgentMetadataResponse.parse(Data((head + "Content-Length: 9000\r\n\r\n").utf8)) == .failure(.tooLarge))
            #expect(AgentMetadataResponse.parse(Data((head + "\r\n" + String(repeating: " ", count: 6_000)).utf8)) == .failure(.tooLarge))
            #expect(AgentMetadataResponse.parse(Data((head + "Content-Length: 5\r\n\r\n{}").utf8)) == .failure(.incomplete))
            #expect(AgentMetadataResponse.parse(Data((head + "Transfer-Encoding: chunked\r\n\r\nFFFFF\r\n").utf8)) == .failure(.tooLarge))
            #expect(AgentMetadataResponse.maxAge("no-store") == nil)
            #expect(AgentMetadataResponse.maxAge("public, max-age=999999") == 3_600)
            #expect(AgentMetadataResponse.maxAge(nil) == 300)
        }

        // MARK: The flow

        @Test
        func `A sign-in raises the sheet, waits, and on approval sends the browser a code with state and iss`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            #expect(page.status == 200)
            #expect(page.header("Content-Type")?.hasPrefix("text/html") == true)
            let html = try #require(String(bytes: page.body, encoding: .utf8))
            #expect(!html.lowercased().contains("<form"))
            #expect(!html.lowercased().contains("<script"))
            #expect(page.header("Content-Security-Policy")?.contains("form-action 'none'") == true)
            #expect(page.header("X-Frame-Options") == "DENY")
            let setCookie = try #require(page.header("Set-Cookie"))
            #expect(setCookie.contains("HttpOnly") && setCookie.contains("Secure") && setCookie.contains("SameSite=Lax"))
            #expect(bench.raised == 1)
            #expect(bench.server.waitingCount == 1)
            let consent = try Self.pick(page, on: bench.server)
            #expect(consent.clientName == "Example Agent")
            #expect(consent.clientHost == "agent.example.com")
            #expect(consent.redirectHost == "agent.example.com")
            #expect(!consent.redirectIsLoopback)
            #expect(consent.requestedScopes == [.reference, .history])

            let query = try #require(Self.waitQuery(page))
            let cookie = Self.cookie(page)
            #expect(bench.server.wait(query: query[...], cookies: cookie).status == 200)

            #expect(bench.server.approve(consent.id, with: AgentGrantDraft(name: "Example Agent", scopes: [.reference], maxLookbackDays: 7)))
            #expect(bench.server.waitingCount == 0)
            let (draft, client) = try #require(bench.issuer.approved.first)
            #expect(draft.scopes == [.reference] && draft.maxLookbackDays == 7)
            #expect(client == AgentRemoteClient(clientID: Self.clientID, clientName: "Example Agent", redirectURI: Self.redirect, resource: Self.origin.resource))

            let sent = bench.server.wait(query: query[...], cookies: cookie)
            #expect(sent.status == 302)
            #expect(sent.header("Location")?.hasPrefix(Self.redirect + "?") == true)
            let parameters = Self.location(sent)
            #expect(parameters["state"] == "xyz")
            #expect(parameters["iss"] == "https://piru.example.org")
            #expect(parameters["code"]?.hasPrefix("piru_ac_") == true)
            // Delivered once.
            #expect(bench.server.wait(query: query[...], cookies: cookie).status == 200)

            let exchanged = try bench.server.token(Self.codeForm(#require(parameters["code"])))
            #expect(exchanged.status == 200)
            #expect(exchanged.header("Pragma") == "no-cache")
            let body = try #require(Self.json(exchanged))
            #expect(body["access_token"] == .string("piru_ag_access"))
            #expect(body["token_type"] == .string("Bearer"))
            #expect(body["refresh_token"] == .string("piru_rt_refresh"))
            #expect(body["expires_in"] == .integer(3_600))
            #expect(body["scope"] == .string("active reference"))
            #expect(bench.issuer.issued.count == 1)
        }

        // MARK: The verification code

        @Test
        func `A code is 8 unambiguous characters, typed in any case with or without its hyphen`() {
            let code = AgentVerificationCode.derive(from: "key")
            #expect(code == AgentVerificationCode.derive(from: "key"))
            #expect(code != AgentVerificationCode.derive(from: "other key"))
            #expect(code.count == 8)
            #expect(code.allSatisfy { !"01OIL".contains($0) })
            let shown = AgentVerificationCode.display(code)
            #expect(shown.count == 9 && shown.dropFirst(4).first == "-")
            #expect(AgentVerificationCode.normalize(shown.lowercased()) == code)
            #expect(AgentVerificationCode.normalize(" \(code.prefix(4)) \(code.suffix(4)) ") == code)
            #expect(AgentVerificationCode.normalize(String(code.dropLast())) == nil)
            #expect(AgentVerificationCode.normalize("ABCD-EFG0") == nil)
            #expect(AgentVerificationCode.normalize("ABCD-EFGO") == nil)
        }

        @Test
        func `The sheet names no sign-in until a code matches, and a wrong code counts`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let code = try #require(Self.shownCode(page))
            #expect(bench.server.check(code: String(code.prefix(5))) == .incomplete)
            let wrong = code.first == "2" ? "3" + code.dropFirst() : "2" + code.dropFirst()
            #expect(bench.server.check(code: wrong) == .wrong(attemptsLeft: AgentOAuthServer.Limits.wrongCodes - 1))
            let consent = try Self.pick(page, on: bench.server)
            #expect(bench.server.approve(consent.id, with: AgentGrantDraft(name: "A", scopes: [.reference])))
            #expect(!bench.server.approve(consent.id, with: AgentGrantDraft(name: "A", scopes: [.reference])))
            #expect(bench.issuer.approved.count == 1)
        }

        @Test
        func `A sign-in no code picked can't be approved`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let id = try #require(Self.waitQuery(page)?.split(separator: "=").last.map(String.init))
            #expect(!bench.server.approve(id, with: AgentGrantDraft(name: "A", scopes: [.reference])))
            #expect(bench.issuer.approved.isEmpty)
            #expect(bench.server.waitingCount == 1)
        }

        @Test
        func `The code picks the sign-in it was shown for, out of two`() async throws {
            let bench = Bench()
            let mine = await bench.authorize(Self.query(["state": "mine"]))
            bench.document = .success(AgentClientMetadata(
                clientID: Self.clientID, clientName: "Look-alike", redirectURIs: [Self.redirect],
            ))
            let theirs = await bench.authorize(Self.query(["state": "theirs"]))
            #expect(bench.server.waitingCount == 2)
            let mineCode = try #require(Self.shownCode(mine))
            #expect(mineCode != Self.shownCode(theirs))

            let picked = try Self.pick(mine, on: bench.server)
            #expect(picked.clientName == "Example Agent")
            #expect(bench.server.approve(picked.id, with: AgentGrantDraft(name: "A", scopes: [.reference])))
            let sentMine = try bench.server.wait(query: #require(Self.waitQuery(mine))[...], cookies: Self.cookie(mine))
            #expect(Self.location(sentMine)["state"] == "mine" && Self.location(sentMine)["code"] != nil)
            let sentTheirs = try bench.server.wait(query: #require(Self.waitQuery(theirs))[...], cookies: Self.cookie(theirs))
            #expect(sentTheirs.status == 200 && sentTheirs.header("Location") == nil)
            #expect(bench.server.waitingCount == 1)
        }

        @Test
        func `Five wrong codes decline every sign-in and refuse new ones for a while`() async throws {
            let bench = Bench()
            let first = await bench.authorize(Self.query())
            let second = await bench.authorize(Self.query())
            let taken = try [#require(Self.shownCode(first)), #require(Self.shownCode(second))]
                .compactMap(AgentVerificationCode.normalize)
            let wrongs = ["22222222", "33333333", "44444444", "55555555", "66666666", "77777777", "88888888"]
                .filter { !taken.contains($0) }
                .prefix(AgentOAuthServer.Limits.wrongCodes)
            for (index, code) in Array(wrongs).enumerated() {
                let result = bench.server.check(code: code)
                if index < wrongs.count - 1 {
                    #expect(result == .wrong(attemptsLeft: AgentOAuthServer.Limits.wrongCodes - index - 1))
                } else {
                    #expect(result == .locked)
                }
            }
            #expect(bench.server.waitingCount == 0)
            // Even the right code is refused now, and the browsers are told no.
            #expect(try bench.server.check(code: #require(Self.shownCode(first))) == .locked)
            let sent = try bench.server.wait(query: #require(Self.waitQuery(second))[...], cookies: Self.cookie(second))
            #expect(Self.location(sent)["error"] == "access_denied")
            #expect(await bench.authorize(Self.query()).status == 429)

            bench.now += AgentOAuthServer.Limits.lockout + 1
            let again = await bench.authorize(Self.query())
            #expect(again.status == 200)
            #expect(try Self.pick(again, on: bench.server).clientName == "Example Agent")
        }

        @Test
        func `Wrong codes spread over more than ten minutes don't add up`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let shown = try #require(Self.shownCode(page))
            let code = try #require(AgentVerificationCode.normalize(shown))
            let wrong = code.first == "2" ? "3" + code.dropFirst() : "2" + code.dropFirst()
            for _ in 0 ..< AgentOAuthServer.Limits.wrongCodes - 1 {
                _ = bench.server.check(code: wrong)
            }
            bench.now += AgentOAuthServer.Limits.wrongCodeWindow
            // The page lapsed with the window; start again and miss once more.
            let fresh = await bench.authorize(Self.query())
            #expect(bench.server.check(code: wrong) == .wrong(attemptsLeft: AgentOAuthServer.Limits.wrongCodes - 1))
            #expect(try Self.pick(fresh, on: bench.server).clientName == "Example Agent")
        }

        @Test
        func `Decline needs no code and declines every sign-in waiting`() async throws {
            let bench = Bench()
            let first = await bench.authorize(Self.query())
            let second = await bench.authorize(Self.query())
            bench.server.declineAll()
            #expect(bench.server.waitingCount == 0)
            for page in [first, second] {
                let sent = try bench.server.wait(query: #require(Self.waitQuery(page))[...], cookies: Self.cookie(page))
                #expect(Self.location(sent)["error"] == "access_denied")
            }
        }

        @Test
        func `The code is shown only on its browser's page, never to the sheet`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let shown = try #require(Self.shownCode(page))
            let code = try #require(AgentVerificationCode.normalize(shown))
            // The page shows it again on every reload, to that browser alone.
            let reload = try bench.server.wait(query: #require(Self.waitQuery(page))[...], cookies: Self.cookie(page))
            #expect(Self.shownCode(reload) == shown)
            let stranger = try bench.server.wait(query: #require(Self.waitQuery(page))[...], cookies: nil)
            #expect(Self.shownCode(stranger) == nil)
            // Nothing the sheet is handed, and nothing the server shows, holds it.
            let consent = try Self.pick(page, on: bench.server)
            for text in [String(reflecting: consent), String(reflecting: bench.server), String(describing: consent)] {
                #expect(!text.contains(code) && !text.contains(shown))
            }
            for child in Mirror(reflecting: consent).children {
                let value = String(describing: child.value)
                #expect(!value.contains(code) && !value.contains(shown))
            }
            // Nor any header of the page.
            #expect(page.headers.allSatisfy { !$0.1.contains(code) && !$0.1.contains(shown) })
        }

        // MARK: Arming

        @Test
        func `Unarmed, a sign-in is refused before anything is fetched, raised or counted against the limit`() async {
            let bench = Bench()
            for _ in 0 ..< AgentOAuthServer.Limits.authorizePerMinute + 5 {
                let refused = await bench.server.authorize(query: Self.query()[...])
                #expect(refused.status == 403 && refused.header("Location") == nil && refused.header("Set-Cookie") == nil)
            }
            #expect(bench.fetched.isEmpty && bench.raised == 0 && bench.server.waitingCount == 0)
            #expect(bench.server.refusedUnarmed == AgentOAuthServer.Limits.authorizePerMinute + 5)
            // None of those counted: the first armed sign-in goes through.
            bench.server.arm(at: bench.now)
            #expect(await bench.server.authorize(query: Self.query()[...]).status == 200)
            #expect(bench.fetched == [Self.clientID] && bench.raised == 1)
        }

        @Test(arguments: ["disarm", "rearm", "lockout", "close"])
        func `A sign-in whose fetch outlasted its arming is refused`(change: String) async {
            let bench = Bench()
            bench.duringFetch = { server in
                switch change {
                case "disarm": server.disarm()
                case "rearm": server.disarm(); server.arm()
                case "lockout":
                    for _ in 0 ..< AgentOAuthServer.Limits.wrongCodes {
                        _ = server.check(code: "ZZZZ-ZZZZ")
                    }
                default: server.close()
                }
            }
            let refused = await bench.authorize()
            #expect(refused.status == 403 && refused.header("Location") == nil && refused.header("Set-Cookie") == nil)
            #expect(bench.raised == 0 && bench.server.waitingCount == 0)
        }

        @Test
        func `Arming lasts five minutes, and ends once a sign-in is approved`() async throws {
            let bench = Bench()
            bench.server.arm(at: bench.now)
            bench.now += AgentOAuthServer.Limits.armed + 1
            #expect(await bench.server.authorize(query: Self.query()[...]).status == 403)

            bench.server.arm(at: bench.now)
            let page = await bench.server.authorize(query: Self.query()[...])
            #expect(bench.server.isArmed(at: bench.now))
            let consent = try Self.pick(page, on: bench.server)
            #expect(bench.server.approve(consent.id, with: AgentGrantDraft(name: "A", scopes: [.reference])))
            #expect(!bench.server.isArmed(at: bench.now))
            #expect(await bench.server.authorize(query: Self.query()[...]).status == 403)
        }

        @Test
        func `Every failed metadata fetch reads the same on the page`() async {
            let bench = Bench()
            var pages: Set<Data> = []
            for failure: AgentClientMetadataFailure in [.unreachableAddress, .connection, .timedOut, .busy, .response(.status(500)), .document(.clientIDMismatch)] {
                bench.document = .failure(failure)
                let page = await bench.authorize()
                #expect(page.status == 400)
                pages.insert(page.body)
            }
            #expect(pages.count == 1)
        }

        // MARK: Token limits

        @Test
        func `Failed token requests never hold up a valid code or refresh token`() async throws {
            let bench = Bench()
            let code = try await approvedCode(bench)
            let junk = Self.codeForm("piru_ac_unknown")
            for _ in 0 ..< AgentOAuthServer.Limits.failedTokensPerMinute {
                #expect(Self.json(bench.server.token(junk))?["error"] == .string("invalid_grant"))
            }
            #expect(Self.json(bench.server.token(junk))?["error"] == .string("slow_down"))
            #expect(bench.server.token(Self.codeForm(code)).status == 200)
            let refresh = Self.form([
                ("grant_type", "refresh_token"), ("refresh_token", "piru_rt_refresh"), ("client_id", Self.clientID), ("resource", Self.origin.resource),
            ])
            #expect(bench.server.token(refresh).status == 200)
            bench.now += 61
            #expect(Self.json(bench.server.token(junk))?["error"] == .string("invalid_grant"))
        }

        // MARK: A refresh whose answer was lost

        private static let refreshForm = form([
            ("grant_type", "refresh_token"), ("refresh_token", "piru_rt_refresh"), ("client_id", clientID), ("resource", origin.resource),
        ])

        @Test
        func `A retried refresh gets the same pair once, within 30 seconds`() throws {
            let bench = Bench()
            bench.issuer.refreshAnswers += [.retry(grantID: Bench.grantID), .retry(grantID: Bench.grantID)]
            let first = try #require(Self.json(bench.server.token(Self.refreshForm)))
            bench.now += AgentRemoteBinding.Lifetime.retryGrace
            let again = try #require(Self.json(bench.server.token(Self.refreshForm)))
            #expect(again["access_token"] == first["access_token"] && again["refresh_token"] == first["refresh_token"])
            #expect(again["access_token"] == .string("piru_ag_access2"))
            // Once: a second retry gets nothing.
            #expect(Self.json(bench.server.token(Self.refreshForm))?["error"] == .string("invalid_grant"))
        }

        @Test
        func `A retry after 30 seconds gets nothing`() {
            let bench = Bench()
            bench.issuer.refreshAnswers += [.retry(grantID: Bench.grantID)]
            #expect(bench.server.token(Self.refreshForm).status == 200)
            bench.now += AgentRemoteBinding.Lifetime.retryGrace + 1
            #expect(Self.json(bench.server.token(Self.refreshForm))?["error"] == .string("invalid_grant"))
        }

        // MARK: Fetching metadata

        @Test
        func `One slow host holds one fetch slot, and only until its deadline`() async {
            let fetcher = AgentClientMetadataFetcher(deadline: .milliseconds(300)) { host, _, _ in
                if host == "slow.example.com" { try? await Task.sleep(for: .seconds(30)) }
                return .failure(.connection)
            }
            let slowID = "https://slow.example.com/client.json"
            let slow = Task { await fetcher.metadata(for: slowID) }
            try? await Task.sleep(for: .milliseconds(50))
            #expect(await fetcher.metadata(for: "https://slow.example.com/other.json") == .failure(.busy))
            #expect(await fetcher.metadata(for: "https://fast.example.com/client.json") == .failure(.connection))
            let started = ContinuousClock.now
            #expect(await slow.value == .failure(.timedOut))
            #expect(ContinuousClock.now - started < .seconds(2))
            #expect(await fetcher.metadata(for: slowID) == .failure(.timedOut))
        }

        @Test
        func `A name lookup answers on its own queue and stops when cancelled`() async {
            #expect(await AgentClientMetadataFetcher.publicAddresses(of: "localhost") == nil)
            let lookup = Task { await AgentAddressLookup.resolve("piru-\(UUID().uuidString).invalid") }
            lookup.cancel()
            let started = ContinuousClock.now
            #expect(await lookup.value == nil)
            #expect(ContinuousClock.now - started < .seconds(1))
        }

        // MARK: Telling the person

        @Test
        func `The sign-in notice names no agent`() {
            let content = AgentConnectPresenter.notificationContent()
            for text in [content.title, content.body] {
                #expect(!text.contains("Example Agent") && !text.contains("agent.example.com"))
            }
            #expect(AgentConnectPresenter.notificationIdentifier == "glass.kagerou.piru.agent-sign-in")
        }

        @Test
        func `Declining sends the browser access_denied`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let consent = try Self.pick(page, on: bench.server)
            bench.server.decline(consent.id)
            let sent = try bench.server.wait(query: #require(Self.waitQuery(page))[...], cookies: Self.cookie(page))
            #expect(Self.location(sent)["error"] == "access_denied")
            #expect(Self.location(sent)["iss"] == "https://piru.example.org")
            #expect(bench.issuer.approved.isEmpty)
        }

        @Test
        func `The waiting page answers only the browser that started the sign-in`() async throws {
            let bench = Bench()
            let page = await bench.authorize(Self.query())
            let consent = try Self.pick(page, on: bench.server)
            bench.server.approve(consent.id, with: AgentGrantDraft(name: "A", scopes: [.reference]))
            let query = try #require(Self.waitQuery(page))
            #expect(bench.server.wait(query: query[...], cookies: nil).status == 403)
            #expect(bench.server.wait(query: query[...], cookies: "piru_wait_\(consent.id)=forged").status == 403)
            #expect(bench.server.wait(query: "request=unknown"[...], cookies: Self.cookie(page)).status == 404)
            #expect(bench.server.wait(query: query[...], cookies: "other=1; " + (Self.cookie(page) ?? "")).status == 302)
        }

        @Test
        func `A client whose document can't be had, or doesn't list the redirect, gets a page and no redirect`() async {
            let bench = Bench()
            bench.document = .failure(.unreachableAddress)
            let unreachable = await bench.authorize(Self.query())
            #expect(unreachable.status == 400 && unreachable.header("Location") == nil)

            bench.document = .success(AgentClientMetadata(clientID: Self.clientID, clientName: "A", redirectURIs: ["https://agent.example.com/other"]))
            let unlisted = await bench.authorize(Self.query())
            #expect(unlisted.status == 400 && unlisted.header("Location") == nil)
            // A bad request with an unlisted redirect is told on the page too.
            let bad = await bench.authorize(Self.query(["code_challenge_method": "plain"]))
            #expect(bad.status == 400 && bad.header("Location") == nil)
            #expect(bench.server.waitingCount == 0 && bench.raised == 0)
        }

        @Test
        func `A bad request from a client whose document lists the redirect goes back to it`() async {
            let bench = Bench()
            let sent = await bench.authorize(Self.query(["code_challenge_method": "plain"]))
            #expect(sent.status == 302)
            #expect(Self.location(sent)["error"] == "invalid_request")
            #expect(Self.location(sent)["state"] == "xyz")
            #expect(Self.location(sent)["iss"] == "https://piru.example.org")
            #expect(bench.raised == 0)
        }

        @Test
        func `Sign-ins are limited in number and rate`() async {
            let bench = Bench()
            for _ in 0 ..< AgentOAuthServer.Limits.maxWaiting {
                _ = await bench.authorize(Self.query())
            }
            let full = await bench.authorize(Self.query())
            #expect(Self.location(full)["error"] == "temporarily_unavailable")
            for _ in 0 ..< AgentOAuthServer.Limits.authorizePerMinute {
                _ = await bench.authorize(Self.query())
            }
            #expect(await bench.authorize(Self.query()).status == 429)
            bench.now += 601
            #expect(bench.server.waitingCount == AgentOAuthServer.Limits.maxWaiting)
            #expect(await bench.authorize(Self.query()).status == 200)
            #expect(bench.server.waitingCount == 1)
        }

        @Test
        func `A code needs its verifier, client and redirect, and works once`() async throws {
            let bench = Bench()
            let wrongVerifier = try await approvedCode(bench)
            #expect(Self.json(bench.server.token(Self.codeForm(wrongVerifier, verifier: String(repeating: "a", count: 43))))?["error"] == .string("invalid_grant"))
            #expect(bench.issuer.discarded.count == 1)
            // Burned by the failed attempt.
            #expect(Self.json(bench.server.token(Self.codeForm(wrongVerifier)))?["error"] == .string("invalid_grant"))

            let wrongRedirect = try await approvedCode(bench)
            #expect(bench.server.token(Self.codeForm(wrongRedirect, redirect: Self.redirect + "x")).status == 400)
            let wrongClient = try await approvedCode(bench)
            #expect(bench.server.token(Self.codeForm(wrongClient, client: "https://evil.example.com/c.json")).status == 400)
            #expect(bench.issuer.issued.isEmpty)

            let good = try await approvedCode(bench)
            #expect(bench.server.token(Self.codeForm(good)).status == 200)
            // The second use ends what the first bought.
            let revokedBefore = bench.issuer.revoked.count
            #expect(bench.server.token(Self.codeForm(good)).status == 400)
            #expect(bench.issuer.revoked.count == revokedBefore + 1)
        }

        @Test
        func `A code lasts 60 seconds, and a lapsed one takes its grant`() async throws {
            let bench = Bench()
            let code = try await approvedCode(bench)
            bench.now += 61
            #expect(bench.server.token(Self.codeForm(code)).status == 400)
            #expect(bench.issuer.issued.isEmpty)

            let unused = try await approvedCode(bench)
            _ = unused
            bench.now += 61
            bench.server.purge(at: bench.now)
            #expect(bench.issuer.discarded.count == 2)
        }

        @Test
        func `The token endpoint refuses what it does not do`() {
            let bench = Bench()
            let refuse = { (parameters: [(String, String)], code: String) in
                let response = bench.server.token(Self.form(parameters))
                #expect(Self.json(response)?["error"] == .string(code), "\(parameters)")
            }
            let resource = ("resource", Self.origin.resource)
            let client = ("client_id", Self.clientID)
            refuse([("grant_type", "password"), client, resource], "unsupported_grant_type")
            refuse([("grant_type", "client_credentials"), client, resource], "unsupported_grant_type")
            refuse([client, resource], "invalid_request")
            refuse([("grant_type", "authorization_code"), resource], "invalid_request")
            refuse([("grant_type", "authorization_code"), client], "invalid_target")
            refuse([("grant_type", "authorization_code"), client, ("resource", "https://other.example.org/mcp")], "invalid_target")
            refuse([("grant_type", "authorization_code"), client, resource], "invalid_request")
            refuse([("grant_type", "authorization_code"), client, resource, ("code", "piru_ac_x"), ("redirect_uri", Self.redirect), ("code_verifier", Self.verifier)], "invalid_grant")
            refuse([("grant_type", "refresh_token"), client, resource, ("refresh_token", "piru_rt_unknown")], "invalid_grant")
            #expect(bench.server.token(Self.form([("grant_type", "authorization_code"), client, resource, ("client_secret", "s")])).status == 401)
            #expect(Self.json(bench.server.token(Data("grant_type=a&grant_type=b".utf8)))?["error"] == .string("invalid_request"))
        }

        @Test
        func `A refresh exchanges at the token endpoint`() throws {
            let bench = Bench()
            let response = bench.server.token(Self.form([
                ("grant_type", "refresh_token"), ("refresh_token", "piru_rt_refresh"), ("client_id", Self.clientID), ("resource", Self.origin.resource),
            ]))
            #expect(response.status == 200)
            #expect(try #require(Self.json(response))["access_token"] == .string("piru_ag_access2"))
            #expect(bench.issuer.refreshes == ["piru_rt_refresh"])
        }

        @Test
        func `Closing drops every sign-in and the grants of unexchanged codes`() async throws {
            let bench = Bench()
            _ = try await approvedCode(bench)
            _ = await bench.authorize(Self.query())
            bench.server.close()
            #expect(bench.server.waitingCount == 0)
            #expect(bench.issuer.discarded.count == 1)
        }

        // MARK: The site

        static func head(_ method: String, _ target: String, host: String = "piru.example.org", fields: [(String, String)] = []) -> HTTPRequestHead {
            HTTPRequestHead(
                method: method, target: target,
                fields: [.init(name: "host", value: host)] + fields.map { .init(name: $0.0, value: $0.1) },
                length: 0, bodyLength: method == "POST" ? 10 : 0,
            )
        }

        @Test
        func `The site answers only its own origin`() {
            let route = { (head: HTTPRequestHead) in AgentRemoteSite.route(head, origin: Self.origin) }
            guard case let .refused(wrongHost) = route(Self.head("GET", AgentRemotePath.authorizationServerMetadata, host: "127.0.0.1:38472")) else {
                Issue.record("A loopback Host was answered")
                return
            }
            #expect(wrongHost.status == 403)
            guard case let .refused(foreign) = route(Self.head("POST", "/mcp", fields: [("origin", "https://evil.example.com")])) else {
                Issue.record("A foreign Origin was answered")
                return
            }
            #expect(foreign.status == 403)
            if case .refused = route(Self.head("GET", AgentRemotePath.authorizationServerMetadata, fields: [("origin", "https://piru.example.org")])) {
                Issue.record("Its own Origin was refused")
            }
        }

        @Test
        func `The site routes each path and refuses the rest`() {
            let route = { (method: String, target: String) in AgentRemoteSite.route(Self.head(method, target), origin: Self.origin) }
            #expect(route("GET", "/.well-known/oauth-protected-resource/mcp") == .document(AgentRemoteMetadata.protectedResource(Self.origin)))
            #expect(route("GET", "/.well-known/oauth-protected-resource") == .document(AgentRemoteMetadata.protectedResource(Self.origin)))
            #expect(route("GET", "/.well-known/oauth-authorization-server") == .document(AgentRemoteMetadata.authorizationServer(Self.origin)))
            #expect(route("GET", "/oauth/authorize?a=1") == .authorize(query: "a=1"))
            #expect(route("GET", "/oauth/authorize/wait?request=r") == .wait(query: "request=r"))
            for (method, target, status) in [
                ("POST", "/oauth/authorize", 405), ("GET", "/oauth/token", 405), ("GET", "/mcp", 405),
                ("GET", "/.well-known/openid-configuration", 404), ("GET", "/oauth/register", 404), ("GET", "/", 404),
                ("GET", "/.well-known/oauth-authorization-server?x", 404), ("POST", "/oauth/token", 400),
            ] {
                guard case let .refused(response) = route(method, target) else {
                    Issue.record("\(method) \(target) was answered")
                    continue
                }
                #expect(response.status == status, "\(method) \(target)")
            }
            let form = Self.head("POST", "/oauth/token", fields: [("content-type", "application/x-www-form-urlencoded")])
            #expect(AgentRemoteSite.route(form, origin: Self.origin) == .token)
        }

        @Test
        func `MCP without a token is challenged with where to sign in`() {
            let head = Self.head("POST", "/mcp", fields: [("content-type", "application/json")])
            guard case let .refused(response) = AgentRemoteSite.route(head, origin: Self.origin) else {
                Issue.record("A request without a token was admitted")
                return
            }
            #expect(response.status == 401)
            #expect(response.header("WWW-Authenticate")?.contains("resource_metadata=\"https://piru.example.org/.well-known/oauth-protected-resource/mcp\"") == true)
            #expect(response.header("WWW-Authenticate")?.contains("error=") == false)
        }

        @Test
        func `MCP answers a remote token for this endpoint, and refuses a token made on this Mac`() async {
            let backend = AgentHostStubBackend()
            let handler = AgentTransportHandler(dispatcher: MCPDispatcher(backend: backend))
            let bench = Bench()
            let site = AgentRemoteSite.site(origin: Self.origin, server: bench.server, handler: handler)
            let body = Data(MCPFixtures.request("tools/list").text.utf8)
            let fields = { (token: String) in
                [
                    ("content-type", "application/json"),
                    ("authorization", "Bearer \(token)"),
                    (MCPHTTP.versionHeader, MCPProtocol.version),
                    (MCPHTTP.methodHeader, "tools/list"),
                ]
            }
            let remote = Self.head("POST", "/mcp", fields: fields(AgentHostStubBackend.remoteToken))
            #expect(site.admit(remote) == .read(maxBodyBytes: MCPProtocol.maxMessageBytes))
            #expect(await site.respond(remote, body).status == 200)

            let local = await site.respond(Self.head("POST", "/mcp", fields: fields(AgentHostStubBackend.goodToken)), body)
            #expect(local.status == 401)
            #expect(local.header("WWW-Authenticate")?.contains("error=\"invalid_token\"") == true)
        }
    }
#endif
