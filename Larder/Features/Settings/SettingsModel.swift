import Foundation
import LocalAuthentication
import Observation
import UIKit
import UniformTypeIdentifiers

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
    /// "Copied…", shown under the key for a moment.
    private(set) var copyNotice: String?

    private let apiKey: ClaudeAPIKey

    init(apiKey: ClaudeAPIKey = ClaudeAPIKey()) {
        self.apiKey = apiKey
    }

    var draftLooksValid: Bool { ClaudeAPIKey.looksValid(keyDraft) }
    var showsKeyField: Bool { keyState == .missing || isEditingKey }

    func load() {
        do {
            try? apiKey.moveToSyncIfNeeded()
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

    /// How long a copied key stays on the clipboard.
    static let clipboardLifetime: TimeInterval = 120

    /// Copies the saved key after Face ID or the passcode, so it can be pasted on another phone
    /// (Universal Clipboard) or sent to someone. It clears itself from the clipboard (Tommy, 15/12).
    func copyKey() async {
        let context = LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                   localizedReason: "Copy your Claude API key") else { return }
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return
        } catch let error as LAError where error.code == .passcodeNotSet {
            errorMessage = "Set a passcode on this phone to copy the key."
            return
        } catch {
            errorMessage = "Couldn't check it's you, so the key wasn't copied."
            return
        }
        do {
            guard let key = try apiKey.load() else {
                keyState = .missing
                return
            }
            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: key]],
                                          options: [.expirationDate: Date.now.addingTimeInterval(Self.clipboardLifetime)])
            errorMessage = nil
            copyNotice = "Copied. It clears from the clipboard in 2 minutes."
        } catch {
            errorMessage = "Couldn't read the key from Keychain."
        }
    }

    /// A pasted key goes into the field, ready to check and save.
    func paste(_ strings: [String]) {
        guard let text = strings.first else { return }
        keyDraft = ClaudeAPIKey.normalised(text)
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
