import Foundation
import Security
import Testing
@testable import Dendrite

@MainActor struct VaultTests {
    private func signedIn() async throws -> (Harness, Credentials) {
        let h = Harness()
        return (h, try await h.flow.signIn())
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
