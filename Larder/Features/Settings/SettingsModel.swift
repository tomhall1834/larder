import Foundation
import Observation

@MainActor
@Observable
final class SettingsModel {
    enum KeyState: Equatable {
        case missing
        case saved
    }

    private(set) var keyState: KeyState = .missing
    var keyDraft = ""
    var isEditingKey = false
    private(set) var errorMessage: String?

    private let apiKey: ClaudeAPIKey

    init(apiKey: ClaudeAPIKey = ClaudeAPIKey()) {
        self.apiKey = apiKey
    }

    var draftLooksValid: Bool { ClaudeAPIKey.looksValid(keyDraft) }
    var showsKeyField: Bool { keyState == .missing || isEditingKey }

    func load() {
        do {
            keyState = try apiKey.load() == nil ? .missing : .saved
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't read the key from Keychain."
        }
    }

    func saveKey() {
        guard draftLooksValid else { return }
        do {
            try apiKey.save(keyDraft)
            keyDraft = ""
            isEditingKey = false
            keyState = .saved
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't save the key to Keychain."
        }
    }

    func cancelEditing() {
        keyDraft = ""
        isEditingKey = false
    }

    func removeKey() {
        do {
            try apiKey.remove()
            keyState = .missing
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't remove the key from Keychain."
        }
    }
}
