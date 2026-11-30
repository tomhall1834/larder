import Foundation

/// The user's Claude API key, kept in Keychain. Never hard-code, log or commit it.
struct ClaudeAPIKey: Sendable {
    static let account = "claude-api-key"

    var keychain = KeychainStore()

    func load() throws -> String? {
        try keychain.string(for: Self.account)
    }

    func save(_ rawKey: String) throws {
        try keychain.set(Self.normalised(rawKey), for: Self.account)
    }

    func remove() throws {
        try keychain.remove(Self.account)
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
