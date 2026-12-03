import CryptoKit
import Foundation

/// Saved meal ideas (LARD-69), so opening the screen again doesn't call Claude unless the pantry
/// has changed. Keyed by a fingerprint of the pantry plus the filters and servings used.
/// The last 5 sets are kept in a file on this phone.
@MainActor
final class IdeasCache {
    struct Entry: Codable, Equatable {
        var pantry: String
        var filters: [String]
        var servings: Int
        var ideas: [Recipe]
        var savedAt: Date
    }

    static let keep = 5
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
                copy.ideas = entry.ideas.map(\.withMealTypes)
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
            .appending(path: "meal-ideas.json")
    }

    /// Ideas saved for exactly this pantry, filters and servings.
    func exact(pantry: String, filters: Set<IdeaFilter>, servings: Int) -> Entry? {
        entries.first { $0.pantry == pantry && $0.filters == Self.key(filters) && $0.servings == servings }
    }

    /// The newest ideas for these filters and servings, from an older pantry.
    func latest(filters: Set<IdeaFilter>, servings: Int) -> Entry? {
        entries.filter { $0.filters == Self.key(filters) && $0.servings == servings }.max { $0.savedAt < $1.savedAt }
    }

    /// Every saved idea for this pantry, whatever the filters, newest set first, once each (LARD-74).
    func ideas(forPantry pantry: String) -> [Recipe] {
        var seen = Set<String>()
        return entries.filter { $0.pantry == pantry }
            .sorted { $0.savedAt > $1.savedAt }
            .flatMap(\.ideas)
            .filter { seen.insert(RecipeMatching.normalised($0.title)).inserted }
    }

    func save(_ ideas: [Recipe], pantry: String, filters: Set<IdeaFilter>, servings: Int, now: Date = .now) {
        entries.removeAll { $0.pantry == pantry && $0.filters == Self.key(filters) && $0.servings == servings }
        entries.append(Entry(pantry: pantry, filters: Self.key(filters), servings: servings, ideas: ideas, savedAt: now))
        entries = Array(entries.sorted { $0.savedAt < $1.savedAt }.suffix(Self.keep))
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private static func key(_ filters: Set<IdeaFilter>) -> [String] { filters.map(\.rawValue).sorted() }
}

/// What about the pantry decides whether saved ideas still fit: each item's name and use-by day.
/// Quantity edits don't count, so using a little of something doesn't cost a new call.
enum PantryFingerprint {
    static func of(_ pantry: [PantryItem], calendar: Calendar = .current) -> String {
        let lines = pantry.map { item -> String in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let day = item.useBy.map { calendar.startOfDay(for: $0).timeIntervalSinceReferenceDate } ?? -1
            return "\(name)|\(Int(day))"
        }.sorted()
        let digest = SHA256.hash(data: Data(lines.joined(separator: "\n").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
