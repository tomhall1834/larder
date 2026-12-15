import Foundation
import Security

enum KeychainError: Error, Equatable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

/// Small wrapper around generic-password Keychain items.
/// Values never leave this type except to the caller, and are never logged.
struct KeychainStore: Sendable {
    let service: String
    /// Synced through iCloud Keychain to the user's other devices (end-to-end encrypted by Apple),
    /// or kept on this device only.
    let synchronizable: Bool

    init(service: String = Bundle.main.bundleIdentifier ?? "com.tommyhall.Larder", synchronizable: Bool = false) {
        self.service = service
        self.synchronizable = synchronizable
    }

    func string(for account: String) throws -> String? {
        var query = matchQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
                throw KeychainError.invalidData
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Whether the saved item syncs through iCloud Keychain; nil if there's no item.
    func isSynchronized(_ account: String) throws -> Bool? {
        var query = matchQuery(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let items = result as? [[String: Any]] ?? []
            // Synced only if every copy is: a device-only one left behind still needs moving.
            return !items.isEmpty && items.allSatisfy { ($0[kSecAttrSynchronizable as String] as? Bool) == true }
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Replaces any saved value, synced or not, with one saved the way this store says.
    func set(_ value: String, for account: String) throws {
        try remove(account)
        var add = baseQuery(account)
        add[kSecValueData as String] = Data(value.utf8)
        if synchronizable {
            // Synced items can't be "this device only"; available after first unlock, as before.
            add[kSecAttrSynchronizable as String] = true
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        } else {
            // This device only: not synced through iCloud Keychain or backups.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    /// Removes the value, synced or not. A synced one goes from the user's other devices too.
    func remove(_ account: String) throws {
        let status = SecItemDelete(matchQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// Finds the item whether it's synced or device-only, so keys saved before syncing still load.
    private func matchQuery(_ account: String) -> [String: Any] {
        var query = baseQuery(account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        return query
    }
}
