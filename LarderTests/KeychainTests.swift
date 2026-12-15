import Foundation
import Testing
@testable import Larder

@Suite(.serialized)
struct KeychainTests {
    let store = KeychainStore(service: "com.tommyhall.Larder.tests.\(UUID().uuidString)")

    @Test func roundTripsAndRemoves() throws {
        #expect(try store.string(for: "k") == nil)
        try store.set("first", for: "k")
        #expect(try store.string(for: "k") == "first")
        try store.set("second", for: "k")
        #expect(try store.string(for: "k") == "second")
        try store.remove("k")
        #expect(try store.string(for: "k") == nil)
        try store.remove("k") // removing twice is fine
    }

    @Test func apiKeyIsNormalisedOnSave() throws {
        let key = ClaudeAPIKey(keychain: store)
        try key.save("  sk-ant-abc123\n def456ghi789  ")
        #expect(try key.load() == "sk-ant-abc123def456ghi789")
        try key.remove()
        #expect(try key.load() == nil)
    }

    @Test(arguments: [
        ("sk-ant-api03-abcdefghijklmnop", true),
        (" sk-ant-api03-abcdefghij klmnop\n", true),
        ("sk-ant-", false),
        ("sk-proj-abcdefghijklmnopqrstuvwxyz", false),
        ("", false),
    ])
    func apiKeyFormatCheck(input: String, expected: Bool) {
        #expect(ClaudeAPIKey.looksValid(input) == expected)
    }
}

/// The Claude key syncs through iCloud Keychain, and a key saved before that moves over (Tommy, 15/12).
@Suite(.serialized)
struct SyncedKeychainTests {
    let service = "com.tommyhall.Larder.tests.\(UUID().uuidString)"

    @Test func syncedStoreRoundTripsAndRemoves() throws {
        let store = KeychainStore(service: service, synchronizable: true)
        try store.set("first", for: "k")
        #expect(try store.string(for: "k") == "first")
        #expect(try store.isSynchronized("k") == true)
        try store.set("second", for: "k")
        #expect(try store.string(for: "k") == "second")
        try store.remove("k")
        #expect(try store.string(for: "k") == nil)
        #expect(try store.isSynchronized("k") == nil)
    }

    @Test func deviceOnlyKeyMovesToSync() throws {
        let old = ClaudeAPIKey(keychain: KeychainStore(service: service, synchronizable: false))
        try old.save("sk-ant-api03-oldphonekey0000")
        let synced = ClaudeAPIKey(keychain: KeychainStore(service: service, synchronizable: true))
        // The synced store still finds the old device-only key.
        #expect(try synced.load() == "sk-ant-api03-oldphonekey0000")
        #expect(try synced.keychain.isSynchronized(ClaudeAPIKey.account) == false)
        try synced.moveToSyncIfNeeded()
        #expect(try synced.keychain.isSynchronized(ClaudeAPIKey.account) == true)
        #expect(try synced.load() == "sk-ant-api03-oldphonekey0000")
        try synced.remove()
        #expect(try synced.load() == nil)
    }

    @Test func movingWithNoKeyDoesNothing() throws {
        let synced = ClaudeAPIKey(keychain: KeychainStore(service: service, synchronizable: true))
        try synced.moveToSyncIfNeeded()
        #expect(try synced.load() == nil)
    }

    @MainActor @Test func pastedKeyIsTidied() {
        let model = SettingsModel(apiKey: ClaudeAPIKey(keychain: KeychainStore(service: service, synchronizable: true)))
        model.paste([" sk-ant-api03-abc\n123 "])
        #expect(model.keyDraft == "sk-ant-api03-abc123")
        model.paste([])
        #expect(model.keyDraft == "sk-ant-api03-abc123")
    }
}
