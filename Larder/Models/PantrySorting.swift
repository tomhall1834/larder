import Foundation

/// How urgent an item's use-by date is. Drives the label colour on Pantry rows:
/// red for urgent, amber for soon, blue tint for fine (docs/design.md).
enum UseByStatus: Equatable, Sendable {
    case pastDate        // use-by before today
    case urgent          // today or tomorrow
    case soon            // 2–3 days
    case fine            // later, or no date

    init(useBy: Date?, now: Date = .now, calendar: Calendar = .current) {
        guard let useBy else { self = .fine; return }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: useBy)).day ?? 0
        switch days {
        case ..<0: self = .pastDate
        case 0...1: self = .urgent
        case 2...3: self = .soon
        default: self = .fine
        }
    }
}

struct PantryGroup: Identifiable, Equatable, Sendable {
    let location: StorageLocation
    let items: [PantryItem]
    var id: StorageLocation { location }
}

enum PantrySorting {
    /// Use-by soonest first. Items without a date go after dated ones, oldest added first
    /// (so the things that have been sitting longest surface). Ties break on name.
    static func areInIncreasingOrder(_ a: PantryItem, _ b: PantryItem) -> Bool {
        switch (a.useBy, b.useBy) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default:
            if a.useBy == nil, a.addedAt != b.addedAt { return a.addedAt < b.addedAt }
            let byName = a.name.localizedStandardCompare(b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.id.uuidString < b.id.uuidString
        }
    }

    static func sorted(_ items: [PantryItem]) -> [PantryItem] {
        items.sorted(by: areInIncreasingOrder)
    }

    /// Things to use in the next few days, past their date included (LARD-90), soonest first.
    static func useSoon(_ items: [PantryItem], within days: Int = 3, now: Date = .now,
                        calendar: Calendar = .current) -> [PantryItem] {
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: days + 1, to: today) else { return [] }
        return sorted(items.filter { item in !item.isStaple && (item.useBy.map { $0 < limit } ?? false) })
    }

    /// Groups in fixed order (fridge, freezer, cupboard), skipping empty locations.
    /// `search` matches names, case- and diacritic-insensitive.
    static func groups(_ items: [PantryItem],
                       location: StorageLocation? = nil,
                       search: String = "") -> [PantryGroup] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        // Staples live in the spice rack, not the fridge, freezer and cupboard lists (LARD-140).
        let filtered = items.filter { item in
            !item.isStaple && (location == nil || item.location == location)
                && (query.isEmpty || item.name.localizedStandardContains(query))
        }
        return StorageLocation.allCases.compactMap { loc in
            let inLoc = filtered.filter { $0.location == loc }
            return inLoc.isEmpty ? nil : PantryGroup(location: loc, items: sorted(inLoc))
        }
    }

    /// Splits groups into two columns of roughly equal row count, keeping order.
    /// Used when the iPhone Duo is unfolded.
    static func columns(_ groups: [PantryGroup]) -> ([PantryGroup], [PantryGroup]) {
        guard groups.count > 1 else { return (groups, []) }
        // Each group costs its rows plus one for the header.
        let sizes = groups.map { $0.items.count + 1 }
        let total = sizes.reduce(0, +)
        // Pick the split point that makes the columns most even; both keep at least one group.
        let best = (1..<groups.count).min { a, b in
            abs(2 * sizes[..<a].reduce(0, +) - total) < abs(2 * sizes[..<b].reduce(0, +) - total)
        } ?? 1
        return (Array(groups[..<best]), Array(groups[best...]))
    }
}

/// The short text on a Pantry row's use-by badge, matching the design:
/// "Tomorrow", "2 days", "2 weeks", "Added 12 Nov".
enum UseByLabel {
    static func text(useBy: Date?, addedAt: Date, location: StorageLocation,
                     now: Date = .now, calendar: Calendar = .current) -> String {
        guard let useBy else {
            // Frozen and cupboard food rarely has a date we track; show its age instead.
            return location == .fridge ? "No date" : "Added \(addedAt.formatted(.dateTime.day().month(.abbreviated)))"
        }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: useBy)).day ?? 0
        switch days {
        case ..<0: return "Past date"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2...13: return "\(days) days"
        case 14...60: return "\(days / 7) weeks"
        default: return useBy.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}
