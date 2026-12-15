import Foundation

/// The user's Claude API key, kept in Keychain. Never hard-code, log or commit it.
/// It syncs through iCloud Keychain to the user's own devices (Tommy, 15/12), not to anyone else's.
struct ClaudeAPIKey: Sendable {
    static let account = "claude-api-key"

    var keychain = KeychainStore(synchronizable: true)

    func load() throws -> String? {
        try keychain.string(for: Self.account)
    }

    func save(_ rawKey: String) throws {
        try keychain.set(Self.normalised(rawKey), for: Self.account)
    }

    /// Removes it from this phone and, as it syncs, the user's other devices.
    func remove() throws {
        try keychain.remove(Self.account)
    }

    /// A key saved before syncing (this device only) is saved again as a synced one, so it reaches
    /// the user's other devices. Does nothing if there's no key or it already syncs.
    func moveToSyncIfNeeded() throws {
        guard keychain.synchronizable, try keychain.isSynchronized(Self.account) == false,
              let key = try load() else { return }
        try keychain.set(key, for: Self.account)
    }

    /// Pasted keys often carry spaces or line breaks.
    static func normalised(_ rawKey: String) -> String {
        rawKey.filter { !$0.isWhitespace }
    }

    /// A light format check so obvious paste mistakes are caught.
    /// It doesn't prove the key works; the first API call does that.
    static func looksValid(_ rawKey: String) -> Bool {
        let key = normalised(rawKey)
        return key.hasPrefix("sk-ant-") && key.count >= 20
    }
}
