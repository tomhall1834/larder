import Foundation
import Testing

/// Every custom-drawn button uses the shared press state (LARD-144). Reads the app's source, so a
/// `.plain` or `.borderless` button (no press state) can't slip back in.
@Suite struct ButtonStyleLintTests {
    /// The app's Swift files, found from this file's place in the repo.
    private var sources: [(name: String, text: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Larder")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        return files.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (url.lastPathComponent, $0) }
        }
    }

    @Test func theSourceIsReadable() {
        #expect(sources.count > 50)
    }

    @Test func noButtonWithoutAPressState() {
        let banned = [".buttonStyle(.plain)", ".buttonStyle(.borderless)", "PlainButtonStyle()", "BorderlessButtonStyle()"]
        let found = sources.flatMap { file in
            banned.filter { file.text.contains($0) }.map { "\(file.name): \($0)" }
        }
        #expect(found.isEmpty, "Use .buttonStyle(.pressable) (or .styleCFilled / .styleCOutline): \(found)")
    }

    /// A tap gesture has no press state: use a Button with `.pressable`. Tapping a row to focus
    /// its text field is fine.
    @Test func noTapGesturesStandingInForButtons() {
        let found = sources.flatMap { file in
            file.text.split(separator: "\n")
                .filter { $0.contains(".onTapGesture") && !$0.contains("focus =") }
                .map { _ in file.name }
        }
        #expect(found.isEmpty, "Use a Button with .buttonStyle(.pressable): \(found)")
    }
}
