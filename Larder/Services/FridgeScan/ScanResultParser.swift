import Foundation

/// One item Claude found in a photo, before the person confirms it.
struct ScannedItem: Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var quantity: Double
    var unit: PantryUnit
    var isConfident: Bool
    /// Days from today until use-by, if Claude suggested one.
    var useByDays: Int?
    var note: String?
    /// Set when the person moves this one item somewhere other than the scan's location.
    var location: StorageLocation?

    func pantryItem(location scanLocation: StorageLocation, now: Date = .now, calendar: Calendar = .current) -> PantryItem {
        PantryItem(id: id,
                   name: name,
                   location: location ?? scanLocation,
                   quantity: quantity,
                   unit: unit,
                   useBy: useByDays.flatMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: now)) },
                   source: .scan,
                   addedAt: now)
    }
}

struct ScanParseResult: Equatable, Sendable {
    var items: [ScannedItem]
    /// Entries that were in the reply but couldn't be used (no name, wrong shape).
    var skipped: Int
}

enum ScanParseError: Error, Equatable {
    /// The reply wasn't JSON, or wasn't `{"items": [...]}`.
    case notJSON
    case missingItems
}

/// Validates Claude's scan reply. We ask for strict JSON (structured outputs),
/// but still check every field: bad entries are skipped and counted, and a reply
/// that isn't the expected shape at all throws, so the UI can show an error.
enum ScanResultParser {
    static let maxNameLength = 80
    static let maxUseByDays = 365

    static func parse(_ text: String) throws(ScanParseError) -> ScanParseResult {
        guard let data = stripCodeFence(text).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data),
              let object = root as? [String: Any]
        else { throw .notJSON }
        guard let entries = object["items"] as? [Any] else { throw .missingItems }

        var items: [ScannedItem] = []
        var skipped = 0
        for entry in entries {
            if let item = item(from: entry) { items.append(item) } else { skipped += 1 }
        }
        return ScanParseResult(items: items, skipped: skipped)
    }

    private static func item(from entry: Any) -> ScannedItem? {
        guard let fields = entry as? [String: Any],
              let rawName = fields["name"] as? String
        else { return nil }
        let name = String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
        guard !name.isEmpty else { return nil }

        // Quantity: positive and finite, else 1. NSNumber covers ints and doubles; bools are excluded.
        var quantity = 1.0
        if let number = fields["quantity"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let value = number.doubleValue
            if value.isFinite, value > 0, value < 100_000 { quantity = value }
        }

        let unit = (fields["unit"] as? String).flatMap(PantryUnit.init(loose:)) ?? .count
        let isConfident = (fields["confidence"] as? String)?.lowercased() != "low"

        var useByDays: Int?
        if let number = fields["use_by_days"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let days = number.intValue
            if (0...maxUseByDays).contains(days) { useByDays = days }
        }

        let note = (fields["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        return ScannedItem(name: name, quantity: quantity, unit: unit, isConfident: isConfident,
                           useByDays: useByDays, note: note?.isEmpty == false ? note : nil)
    }

    /// Structured outputs shouldn't wrap JSON in ``` fences, but tolerate it.
    private static func stripCodeFence(_ text: String) -> String {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        if let firstNewline = trimmed.firstIndex(of: "\n") { trimmed = String(trimmed[firstNewline...]) }
        if trimmed.hasSuffix("```") { trimmed.removeLast(3) }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
