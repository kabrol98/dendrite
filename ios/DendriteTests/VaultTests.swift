import Foundation
import Security
import Testing
@testable import Dendrite

@MainActor struct VaultTests {
    private func signedIn() async throws -> (Harness, Credentials) {
        let h = Harness()
        return (h, try await h.flow.signIn())
    }

    @Test func aFreshTokenIsNotRefreshed() async throws {
        let (h, saved) = try await signedIn()
        #expect(try await h.vault.accessToken() == saved.accessToken)
        #expect(h.grants("refresh_token").isEmpty)
    }

    @Test func anExpiredTokenIsRefreshedAndSavedTogether() async throws {
        let (h, old) = try await signedIn()
        h.clock.advance(3600)
        let token = try await h.vault.accessToken()
        let new = try #require(h.store.credentials)
        #expect(token == new.accessToken && token != old.accessToken)
        #expect(new.refreshToken != old.refreshToken && new.expiresAt > old.expiresAt)
        #expect(new.clientID == old.clientID && new.idToken == old.idToken)
        #expect(h.grants("refresh_token").first?["client_id"] == old.clientID)
    }

    @Test func concurrentCallersShareOneRefresh() async throws {
        let (h, _) = try await signedIn()
        h.provider.respond = { _ in try await Task.sleep(for: .milliseconds(50)); return nil }
        h.clock.advance(3600)
        let vault = h.vault
        let callers = (0..<20).map { _ in Task { try await vault.accessToken() } }
        var tokens: Set<String> = []
        for caller in callers { tokens.insert(try await caller.value) }
        #expect(tokens.count == 1)
        #expect(h.grants("refresh_token").count == 1)
    }

    @Test func aFailedSaveKeepsTheNewTokenAndRetriesOnlyTheSave() async throws {
        let (h, old) = try await signedIn()
        h.clock.advance(3600)
        h.store.failWrites([.credentials])
        #expect(await kind { _ = try await h.vault.accessToken() } == MemoryStore.error.kind)
        #expect(h.store.credentials == old, "the old item must be intact, not half written")
        #expect(await kind { try await h.inference.generate(.text, model: "m") { _ in } } == MemoryStore.error.kind)
        #expect(h.requests("/responses").isEmpty)

        h.store.failWrites([])
        let token = try await h.vault.accessToken()
        #expect(h.store.credentials?.accessToken == token && token != old.accessToken)
        #expect(h.grants("refresh_token").count == 1, "a used refresh token must never be sent again")
    }

    @Test func aFailedSaveDuringSignInLeavesNoPartialAccess() async throws {
        let h = Harness()
        h.store.failWrites([.credentials])
        #expect(await h.failure() == MemoryStore.error.kind)
        #expect(h.store.credentials == nil && h.store.registration?.clientID != nil)
        #expect(try await h.vault.credentials() == nil)
    }

    @Test func aHostIDThatCannotBeSavedStopsSignIn() async throws {
        let h = Harness()
        h.store.failWrites([.registration])
        #expect(await h.failure() == MemoryStore.error.kind)
        #expect(h.browser.opened.isEmpty && h.provider.requests.isEmpty)
    }

    @Test func cancellingTheCallerDoesNotLoseARotatedToken() async throws {
        let (h, old) = try await signedIn()
        h.provider.respond = { _ in try? await Task.sleep(for: .milliseconds(80)); return nil }
        h.clock.advance(3600)
        let task = Task { try await h.inference.generate(.text, model: "m") { _ in } }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        // The caller doesn't wait for it, but the renewal still finishes and is saved.
        try await wait(for: "the new token") { h.store.credentials?.refreshToken != old.refreshToken }
        #expect(h.requests("/responses").isEmpty)
    }

    @Test(arguments: OAuthClient.terminalRefreshCodes.sorted())
    func terminalRefreshErrorsClearTokensButKeepTheRegistration(code: String) async throws {
        let (h, saved) = try await signedIn()
        h.provider.respond = { _ in (400, MockProvider.json(["error": code])) }
        h.clock.advance(3600)
        #expect(await kind { _ = try await h.vault.accessToken() } == .revoked)
        #expect(h.store.credentials == nil && h.store.registration?.clientID == saved.clientID)
        h.provider.respond = { _ in nil }
        #expect(try await h.flow.signIn().clientID == saved.clientID)
        #expect(h.provider.registered == 1)
    }

    @Test(arguments: [(503, "server_error"), (400, "invalid_client"), (429, "rate_limited")])
    func otherRefreshErrorsKeepTokens(status: Int, code: String) async throws {
        let (h, saved) = try await signedIn()
        h.provider.respond = { _ in (status, MockProvider.json(["error": ["code": code]])) }
        h.clock.advance(3600)
        #expect(await kind { _ = try await h.vault.accessToken() } == .provider(ProviderError(status: status, rawCode: code, requestID: "req_" + String(repeating: "0", count: 32))))
        #expect(h.store.credentials == saved)
    }

    @Test func aRefreshThatDropsThePlanScopeStopsRequests() async throws {
        let (h, _) = try await signedIn()
        h.provider.editTokens = { $0["scope"] = "openid" }
        h.clock.advance(3600)
        #expect(await kind { _ = try await h.vault.accessToken() } == .noPlanAccess)
        #expect(h.store.credentials?.hasPlan == false)
    }

    @Test func disconnectRevokesAndClearsButKeepsIdentifiers() async throws {
        let (h, saved) = try await signedIn()
        let registration = h.store.registration
        #expect(try await h.vault.disconnect() == .confirmed)
        #expect(MockProvider.fields(h.requests("/revoke")[0]) == ["token": saved.refreshToken!, "token_type_hint": "refresh_token", "client_id": saved.clientID])
        #expect(h.store.credentials == nil && h.store.registration == registration)
        #expect(await kind { _ = try await h.vault.accessToken() } == .notSignedIn)
        _ = try await h.flow.signIn()
        #expect(h.browser.query["id_token_hint"] == nil && h.browser.query["client_id"] == saved.clientID)
    }

    @Test func disconnectClearsLocallyWhenOffline() async throws {
        let (h, _) = try await signedIn()
        h.provider.scenario = .offline
        #expect(try await h.vault.disconnect() == .notConfirmed)
        #expect(h.store.credentials == nil)
    }

    /// Holds requests to `path` until the gate opens.
    private func stall(_ h: Harness, _ path: String) -> Gate {
        let gate = Gate()
        h.provider.respond = { request in
            if request.url!.path().hasSuffix(path) { await gate.pass() }
            return nil
        }
        return gate
    }

    /// The server can refuse a request while Disconnect is still asking where to revoke access.
    @Test func aRejectionDuringDisconnectNeverRenewsAccess() async throws {
        let (h, old) = try await signedIn()
        let before = h.requests("openid-configuration").count, gate = stall(h, "openid-configuration")
        async let disconnected = h.vault.disconnect()
        try await wait(for: "the revocation") { h.requests("openid-configuration").count > before }
        #expect(await kind { _ = try await h.vault.accessToken(rejected: old.accessToken) } == .notSignedIn)
        #expect(await kind { _ = try await h.vault.accessToken() } == .notSignedIn)
        gate.open()
        #expect(try await disconnected == .confirmed)
        #expect(h.grants("refresh_token").isEmpty && h.store.credentials == nil)
        // A later sign-in works, and a late rejection of the old token doesn't touch it.
        let new = try await h.flow.signIn()
        #expect(try await h.vault.accessToken(rejected: old.accessToken) == new.accessToken && h.grants("refresh_token").isEmpty)
    }

    @Test func disconnectWaitsForARenewalThatHadStarted() async throws {
        let (h, old) = try await signedIn()
        h.clock.advance(3600)
        let gate = stall(h, "/oauth/token"), vault = h.vault
        let caller = Task { try await vault.accessToken() }
        try await wait(for: "the renewal") { h.grants("refresh_token").count == 1 }
        async let disconnected = vault.disconnect()
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.requests("/revoke").isEmpty)
        gate.open()
        #expect(try await disconnected == .confirmed)
        // The renewed token is the one to revoke, and nobody gets to use it.
        let revoked = try #require(h.requests("/revoke").first.map(MockProvider.fields))
        #expect(revoked["token"]?.isEmpty == false && revoked["token"] != old.refreshToken)
        #expect(await kind { _ = try await caller.value } == .notSignedIn)
        #expect(h.store.credentials == nil && h.grants("refresh_token").count == 1)
    }

    @Test func signingInWorksAfterARevocationThatFailed() async throws {
        let (h, _) = try await signedIn()
        h.provider.respond = { $0.url!.path().hasSuffix("/revoke") ? (400, MockProvider.json(["error": "invalid_request"])) : nil }
        #expect(try await h.vault.disconnect() == .notConfirmed)
        let new = try await h.flow.signIn()
        #expect(try await h.vault.accessToken() == new.accessToken)
        h.clock.advance(3600)
        #expect(try await h.vault.accessToken() != new.accessToken)
    }

    @Test func aCancelledRequestThatIsRejectedRenewsNothing() async throws {
        let (h, old) = try await signedIn()
        let gate = Gate()
        h.provider.respond = { request in
            guard request.url!.path().hasSuffix("/responses") else { return nil }
            await gate.pass()
            return (401, MockProvider.json(["error": ["code": "invalid_token"]]))
        }
        let inference = h.inference
        let task = Task { try await inference.generate(.text, model: "m") { _ in } }
        try await wait(for: "the request") { h.requests("/responses").count == 1 }
        task.cancel()
        gate.open()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(h.grants("refresh_token").isEmpty && h.store.credentials == old)
    }

    @Test func forgettingTheRegistrationKeepsTheHostID() async throws {
        let (h, saved) = try await signedIn()
        let host = h.store.registration?.hostID
        try await h.vault.forgetRegistration()
        #expect(h.store.registration?.clientID == saved.clientID, "ignored while signed in")
        _ = try await h.vault.disconnect()
        try await h.vault.forgetRegistration()
        #expect(h.store.registration == Registration(hostID: host!))
    }

    @Test func keychainItemIsDeviceOnlyAndReplacedInPlace() throws {
        let store = KeychainStore(service: "dendrite.test-\(UUID())")
        defer { SecretItem.allCases.forEach { try? store.delete($0) } }
        #expect(try store.read(.credentials) == nil)
        try store.write(.credentials, Data("one".utf8))
        try store.write(.credentials, Data("two".utf8))
        #expect(try store.read(.credentials) == Data("two".utf8))
        #expect(try store.read(.registration) == nil)

        var result: CFTypeRef?
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: store.service, kSecMatchLimit: kSecMatchLimitAll,
                                      kSecAttrSynchronizable: kSecAttrSynchronizableAny, kSecReturnAttributes: true]
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let items = try #require(result as? [[CFString: Any]])
        #expect(items.count == 1)
        #expect(items[0][kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect((items[0][kSecAttrSynchronizable] as? NSNumber)?.boolValue != true)
        try store.delete(.credentials)
        #expect(try store.read(.credentials) == nil)
    }
}
