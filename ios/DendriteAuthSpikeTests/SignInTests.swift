import CryptoKit
import Foundation
import Testing
@testable import DendriteAuthSpike

@MainActor struct SignInTests {
    @Test func successSavesVerifiedAccessAndClosesTheSheet() async throws {
        let h = Harness()
        let result = try await h.flow.signIn()
        #expect(result.hasPlan)
        #expect(h.store.credentials == result)
        #expect(h.store.registration?.clientID == result.clientID)
        #expect(h.store.registration?.subject == "mock-subject")
        #expect(h.browser.closeCount == 1)
        let stored = String(decoding: try h.store.read(.credentials)!, as: UTF8.self)
        #expect(!stored.contains("mock.student") && !stored.contains("Mock Student"))
    }

    @Test func firstRegistrationSendsTheDocumentedParameters() throws {
        let attempt = Attempt()
        let registration = Registration(hostID: "urn:uuid:fake-host")
        let url = attempt.authorizationURL(ProviderConfig.openAI.authorizeURL, redirect: "http://127.0.0.1:5000/auth/callback",
                                           registration: registration, idTokenHint: nil, askForConsent: false)
        #expect(url.absoluteString.hasPrefix("https://auth.openai.com/api/accounts/authorize?"))
        #expect(FakeBrowser.query(url) == [
            "client_id": "dynamic_agent_client", "agent_name_hint": "Dendrite", "ext_agent_host_id": "urn:uuid:fake-host",
            "response_type": "code", "redirect_uri": "http://127.0.0.1:5000/auth/callback",
            "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
            "resource": "https://api.openai.com/v1", "state": attempt.state, "nonce": attempt.nonce,
            "code_challenge_method": "S256",
            "code_challenge": Encoding.base64URL(Data(SHA256.hash(data: Data(attempt.verifier.utf8)))),
        ])
        #expect((43...128).contains(attempt.verifier.count))
        let other = Attempt()
        #expect(Set([attempt.state, attempt.nonce, attempt.verifier, other.state, other.nonce, other.verifier]).count == 6)
    }

    @Test func tokenRequestsUseTheDocumentedEndpointAndFields() async throws {
        let h = Harness()
        let body = MockProvider.json(["access_token": "a", "token_type": "Bearer", "expires_in": 3600])
        h.provider.respond = { _ in (200, body) }
        let live = OAuthClient(config: .openAI, transport: h.provider, log: h.oauth.log)
        let attempt = Attempt()
        let callback = try Callback([.init(name: "state", value: attempt.state), .init(name: "code", value: "c+/="), .init(name: "client_id", value: "id")],
                                    attempt: attempt, savedClientID: nil, issuer: "x", log: h.oauth.log)
        _ = try await live.exchange(callback, attempt: attempt, redirect: "http://127.0.0.1:5000/auth/callback")
        _ = try await live.refresh("r", clientID: "id")
        #expect(h.provider.requests.allSatisfy { $0.url?.absoluteString == "https://auth.openai.com/api/accounts/oauth/token" && $0.httpMethod == "POST" })
        #expect(MockProvider.fields(h.provider.requests[0]) == [
            "grant_type": "authorization_code", "client_id": "id", "code": "c+/=", "code_verifier": attempt.verifier,
            "redirect_uri": "http://127.0.0.1:5000/auth/callback", "resource": "https://api.openai.com/v1"])
        #expect(MockProvider.fields(h.provider.requests[1]) == [
            "grant_type": "refresh_token", "client_id": "id", "refresh_token": "r", "resource": "https://api.openai.com/v1"])
    }

    @Test func signingInAgainReusesClientHostAndPath() async throws {
        let h = Harness()
        let first = try await h.flow.signIn()
        let firstQuery = h.browser.query
        h.browser.edit = { $0.removeAll { $0.name == "client_id" } } // Allowed when returning.
        _ = try await h.flow.signIn()
        let second = h.browser.query
        #expect(second["client_id"] == first.clientID)
        #expect(second["agent_name_hint"] == nil)
        #expect(second["id_token_hint"] == first.idToken)
        #expect(second["ext_agent_host_id"] == firstQuery["ext_agent_host_id"])
        #expect(second["state"] != firstQuery["state"])
        #expect(URL(string: second["redirect_uri"]!)!.path() == "/auth/callback")
        #expect(h.provider.registered == 1)
    }

    @Test func interruptedRegistrationKeepsItsClientID() async throws {
        let h = Harness()
        h.provider.respond = { $0.url!.path().hasSuffix("/oauth/token") ? (503, Data()) : nil }
        #expect(await h.failure() == .provider(ProviderError(status: 503, rawCode: nil, requestID: "req_" + String(repeating: "0", count: 32))))
        let saved = try #require(h.store.registration)
        #expect(saved.clientID != nil && h.store.credentials == nil)

        // A new app launch over the same store.
        let next = Harness(store: h.store)
        let result = try await next.flow.signIn()
        #expect(result.clientID == saved.clientID)
        #expect(h.store.registration?.hostID == saved.hostID)
        #expect(next.provider.registered == 0)
    }

    @Test func closingTheSheetIsACancellation() async throws {
        let h = Harness()
        h.browser.action = .closeSheet
        #expect(await h.failure() == .userCancelled)
        let host = h.store.registration?.hostID
        #expect(host != nil && h.store.credentials == nil && h.grants("authorization_code").isEmpty)
        h.browser.action = .decide(.approve)
        _ = try await h.flow.signIn()
        #expect(h.store.registration?.hostID == host)
    }

    @Test func aDeadListenerIsReportedAndRetryWorks() async throws {
        let h = Harness()
        h.browser.action = .killListenerThenClose
        #expect(await h.failure() == .listenerStopped)
        h.browser.action = .decide(.approve)
        #expect(await h.failure() == nil)
    }

    @Test func returningToTheAppDetectsADeadListener() async throws {
        let h = Harness()
        h.browser.action = .wait
        async let result = h.failure()
        while h.browser.opened.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        await h.receiver.checkListener()
        #expect(h.browser.closeCount == 0, "a live listener must not end the attempt")
        h.browser.killListener()
        try await Task.sleep(for: .milliseconds(50))
        await h.receiver.checkListener()
        #expect(await result == .listenerStopped)
        #expect(h.browser.closeCount == 1)
    }

    @Test func aListenerClosedByTheSystemEndsTheAttempt() async throws {
        let h = Harness()
        h.browser.action = .wait
        h.receiver.onListening = { $0.simulateDeath() }
        #expect(await h.failure() == .listenerStopped)
    }

    @Test func cancellingTheTaskClosesTheSheet() async throws {
        let h = Harness()
        h.browser.action = .wait
        let task = Task { try await h.flow.signIn() }
        while h.browser.opened.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(h.browser.closeCount == 1)
    }

    @Test(arguments: [
        ("state", nil, Failure.Kind.missingState), ("state", "wrong", .wrongState), ("iss", "https://evil.invalid", .wrongIssuer),
        ("code", nil, .invalidCallback), ("client_id", nil, .missingClientID), ("client_id", "dynamic_agent_client", .missingClientID),
    ] as [(String, String?, Failure.Kind)])
    func badCallbacksAreRejectedBeforeTheExchange(name: String, value: String?, expected: Failure.Kind) async throws {
        let h = Harness()
        h.browser.edit = { items in
            items.removeAll { $0.name == name }
            if let value { items.append(.init(name: name, value: value)) }
        }
        #expect(await h.failure() == expected)
        #expect(h.grants("authorization_code").isEmpty)
        #expect(h.store.registration?.clientID == nil && h.store.credentials == nil)
    }

    @Test func repeatedParametersAndSwappedClientsAreRejected() async throws {
        let h = Harness()
        h.browser.edit = { $0.append(.init(name: "code", value: "second")) }
        #expect(await h.failure() == .invalidCallback)
        h.browser.edit = { $0.append(.init(name: "iss", value: MockProvider.config.issuer)) } // A correct issuer is fine.
        let saved = try await h.flow.signIn()
        h.browser.edit = { items in items = items.map { $0.name == "client_id" ? .init(name: "client_id", value: "other") : $0 } }
        #expect(await h.failure() == .wrongClientID)
        #expect(h.store.credentials == saved)
    }

    @Test func decliningStopsBeforeTheExchange() async throws {
        let h = Harness()
        h.browser.action = .decide(.decline)
        #expect(await h.failure() == .denied(ProviderError(status: nil, rawCode: "access_denied")))
        #expect(h.grants("authorization_code").isEmpty)
        #expect(h.log.text.contains("registration FAIL: authorization returned an error code=access_denied"))
    }

    @Test func missingPlanScopeIsSignedInWithoutAccess() async throws {
        let h = Harness()
        h.browser.action = .decide(.withoutPlan)
        let result = try await h.flow.signIn()
        #expect(!result.hasPlan && h.store.credentials != nil)
        #expect(await kind { _ = try await h.inference.models() } == .noPlanAccess)
        #expect(h.requests("/models").isEmpty)
        #expect(h.log.text.contains("scopes FAIL: plan usage not granted"))

        h.browser.action = .decide(.approve)
        #expect(try await h.flow.signIn(askForConsent: true).hasPlan)
        #expect(h.browser.query["prompt"] == "consent")
        #expect(h.browser.query["scope"]?.contains(ProviderConfig.planScope) == true)
        #expect(h.browser.query["client_id"] == result.clientID)
    }

    @Test func aMissingScopeFieldIsNotTreatedAsPlanAccess() async throws {
        let h = Harness()
        h.provider.editTokens = { $0["scope"] = nil }
        #expect(try await h.flow.signIn().hasPlan == false)
    }

    @Test func anotherAccountDoesNotReplaceTheSavedOne() async throws {
        let h = Harness()
        let saved = try await h.flow.signIn()
        h.provider.editClaims = { $0["sub"] = "someone-else" }
        #expect(await h.failure() == .wrongAccount)
        #expect(h.store.credentials == saved)
    }

    @Test func anOfflineStartDoesNotOpenTheSheet() async throws {
        let h = Harness()
        h.provider.scenario = .offline
        #expect(await h.failure() == .network(URLError.notConnectedToInternet.rawValue))
        #expect(h.browser.opened.isEmpty)
    }

    @Test func discoveryCannotPointKeysAtAnotherHost() async throws {
        let h = Harness()
        let issuer = MockProvider.config.issuer
        let body = MockProvider.json(["issuer": issuer, "jwks_uri": "https://evil.invalid/keys", "revocation_endpoint": issuer + "/revoke"])
        h.provider.respond = { $0.url!.path().contains("openid-configuration") ? (200, body) : nil }
        #expect(await h.failure() == .malformed)
        #expect(h.browser.opened.isEmpty)
    }

    // MARK: ID token

    @Test(arguments: [
        ("iss", "https://evil.invalid", Failure.Kind.wrongTokenIssuer), ("aud", "other-client", .wrongAudience),
        ("aud", "dynamic_agent_client", .wrongAudience), ("nonce", "other", .wrongNonce), ("nonce", nil, .wrongNonce),
        ("sub", " ", .missingSubject), ("exp", nil, .badTokenFormat), ("iat", nil, .badTokenFormat),
    ] as [(String, String?, Failure.Kind)])
    func badClaimsAreRejected(name: String, value: String?, expected: Failure.Kind) async throws {
        let h = Harness()
        h.provider.editClaims = { $0[name] = value }
        #expect(await h.failure() == expected)
        #expect(h.store.credentials == nil)
        #expect(h.log.text.contains("id-token FAIL"))
    }

    @Test func expiredIDTokenIsRejected() async throws {
        let h = Harness()
        h.provider.editClaims = { $0["exp"] = Date.now.timeIntervalSince1970 - 10 }
        #expect(await h.failure() == .expired)
        #expect(h.store.credentials == nil)
    }

    @Test func badSignatureIsRejected() async throws {
        let h = Harness()
        h.provider.scenario = .badSignature
        #expect(await h.failure() == .badSignature)
        #expect(h.store.credentials == nil)
    }

    @Test func alteredOrUnsignedTokensAreRejected() async throws {
        let h = Harness()
        let result = try await h.flow.signIn()
        let nonce = h.browser.query["nonce"]!
        let keys = try await h.oauth.signingKeys(h.oauth.discovery())
        let verifier = IDTokenVerifier(issuer: MockProvider.config.issuer, clientID: result.clientID, nonce: nonce)
        #expect(try verifier.verify(result.idToken, keys: keys, now: .now) == "mock-subject")
        let parts = result.idToken.split(separator: ".").map(String.init)
        func header(_ fields: [String: String]) -> String { Encoding.base64URL(MockProvider.json(fields)) }
        func check(_ token: String) -> Failure.Kind? { do { _ = try verifier.verify(token, keys: keys, now: .now); return nil } catch { return (error as? Failure)?.kind } }
        var claims = Encoding.dataFromBase64URL(parts[1])!
        claims.append(0x20)
        #expect(check("\(parts[0]).\(Encoding.base64URL(claims)).\(parts[2])") == .badSignature)
        #expect(check("\(header(["alg": "none", "kid": "mock-key"])).\(parts[1]).") == .badTokenFormat)
        #expect(check("\(header(["alg": "HS256", "kid": "mock-key"])).\(parts[1]).\(parts[2])") == .badTokenFormat)
        #expect(check("\(header(["alg": "RS256", "kid": "new"])).\(parts[1]).\(parts[2])") == .unknownKey)
        #expect(check("not-a-token") == .badTokenFormat)
    }

    @Test func aRotatedSigningKeyIsFetchedOnce() async throws {
        let h = Harness()
        let stale = MockProvider.json(["keys": [["kty": "RSA", "kid": "old"]]])
        var calls = 0
        h.provider.respond = { request in
            guard request.url!.path() == "/keys" else { return nil }
            calls += 1
            return calls == 1 ? (200, stale) : nil
        }
        #expect(await h.failure() == nil)
        #expect(calls == 2)
    }

    /// Reads OpenAI's real published key format without using the network.
    @Test func publishedKeyFormatDecodes() throws {
        let json = #"{"keys":[{"kty":"RSA","kid":"k","use":"sig","alg":"RS256","n":"AQAB","e":"AQAB","x5c":["ignored"]}]}"#
        #expect(try JSONDecoder().decode(SigningKeys.self, from: Data(json.utf8)).keys.count == 1)
    }
}
