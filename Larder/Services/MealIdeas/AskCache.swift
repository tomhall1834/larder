import Foundation

/// Saved answers to "Ask for a recipe" (LARD-78), so asking the same thing again costs nothing.
/// Keyed by the ask (ignoring case, spacing and punctuation) and servings, not the pantry: what's
/// in and what to buy is worked out live from each option's pantry ids. The last 20 asks are kept
/// in a file on this phone.
@MainActor
final class AskCache {
    struct Entry: Codable, Equatable {
        /// As typed, for showing again.
        var ask: String
        var key: String
        var servings: Int
        var options: [Recipe]
        var savedAt: Date
    }

    static let keep = 20
    private let file: URL?
    private(set) var entries: [Entry]

    /// `file` nil keeps it in memory only (previews and tests).
    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            // Ideas saved before LARD-79 get meal types from their titles, once.
            let filled = saved.map { entry -> Entry in
                var copy = entry
                copy.options = entry.options.map(\.withMealTypes)
                return copy
            }
            entries = filled
            if filled != saved, let data = try? JSONEncoder().encode(filled) {
                try? data.write(to: file, options: .atomic)
            }
        } else {
            entries = []
        }
    }

    static var standardFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "recipe-asks.json")
    }

    /// "Sourdough bread!", "sourdough  bread" and "Sourdough Bread" are the same ask.
    static func key(_ ask: String) -> String {
        let words = ask.lowercased()
            .folding(options: [.diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        // "a recipe for sourdough bread" and "sourdough bread" too.
        let filler: Set<String> = ["a", "an", "the", "recipe", "recipes", "for", "me", "give", "please", "some", "how", "to", "make", "i", "want"]
        let kept = words.filter { !filler.contains($0) }
        return (kept.isEmpty ? words : kept).joined(separator: " ")
    }

    func entry(for ask: String, servings: Int) -> Entry? {
        let key = Self.key(ask)
        return entries.first { $0.key == key && $0.servings == servings }
    }

    /// The asks saved, newest first, for suggestions under the box.
    var recent: [String] { entries.sorted { $0.savedAt > $1.savedAt }.map(\.ask) }

    func save(_ options: [Recipe], ask: String, servings: Int, now: Date = .now) {
        let key = Self.key(ask)
        entries.removeAll { $0.key == key && $0.servings == servings }
        entries.append(Entry(ask: ask, key: key, servings: servings, options: options, savedAt: now))
        entries = Array(entries.sorted { $0.savedAt < $1.savedAt }.suffix(Self.keep))
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
