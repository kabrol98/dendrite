import Foundation
import Security

public enum SecretItem: String, Sendable, CaseIterable {
    /// Host ID, issued client ID and verified subject. Kept after disconnecting.
    case registration
    /// Tokens and granted scopes. Written as one item, so a save is all or nothing.
    case credentials
}

public protocol SecretStore: Sendable {
    func read(_ item: SecretItem) throws -> Data?
    func write(_ item: SecretItem, _ data: Data) throws
    func delete(_ item: SecretItem) throws
}

/// Device-only Keychain items that do not sync or move to another device in a backup.
public struct KeychainStore: SecretStore {
    public let service: String

    public init(service: String) {
        self.service = service
    }

    private func query(_ item: SecretItem) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: item.rawValue,
         kSecAttrSynchronizable: false]
    }

    public func read(_ item: SecretItem) throws -> Data? {
        var query = query(item)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(.storage, .storage(Int(status))) }
        return data
    }

    public func write(_ item: SecretItem, _ data: Data) throws {
        // Not WhenUnlocked: if the iPad locks during a refresh, the replacement token must still be saved.
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(item) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(item).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(.storage, .storage(Int(status))) }
    }

    public func delete(_ item: SecretItem) throws {
        let status = SecItemDelete(query(item) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(.storage, .storage(Int(status))) }
    }
}
