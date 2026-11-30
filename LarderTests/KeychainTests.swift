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
