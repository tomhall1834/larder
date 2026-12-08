import Foundation

/// Stockfit Plus (LARD-142, canvas page "Subscribe and share"). Screens only, with stub data and
/// behind a flag: StoreKit 2, Family Sharing and the Claude proxy need the paid developer account.
/// Nothing here charges anyone or talks to a server.
enum Plus {
    /// Off unless turned on with `-LarderPlusPreview` or the `plus.preview` setting.
    static let flagKey = "plus.preview"

    static func isPreviewOn(defaults: UserDefaults = .standard,
                            arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains("-LarderPlusPreview") || defaults.bool(forKey: flagKey)
    }

    static let trialDays = 14
    static let yearlyPence = 3_999
    static let monthlyPence = 499
    /// What a friend's link gives them.
    static let friendWeeks = 4
    /// What you get for each friend who counts, and the most you can earn.
    static let weeksPerFriend = 1
    static let maxBonusWeeks = 4
    /// A friend counts once they've logged something on this many days.
    static let daysToCount = 3
    /// AI actions a month on Plus: about three times what most households use.
    static let monthlyAllowance = 300

    static func price(_ pence: Int) -> String {
        (Decimal(pence) / 100).formatted(.currency(code: "GBP"))
    }

    /// "£3.33 a month, save 33%".
    static var yearlyDeal: String {
        let perMonth = Int((Double(yearlyPence) / 12).rounded())
        let saving = Int(((1 - Double(yearlyPence) / Double(monthlyPence * 12)) * 100).rounded())
        return "\(price(perMonth)) a month, save \(saving)%"
    }

    struct Friend: Identifiable, Equatable, Sendable {
        enum State: Equatable, Sendable { case invited, joined(daysLogged: Int) }
        let id = UUID()
        let name: String
        let state: State

        var counts: Bool {
            if case .joined(let days) = state { return days >= Plus.daysToCount }
            return false
        }

        var stateText: String {
            switch state {
            case .invited: "Invited"
            case .joined(let days): "Joined, day \(days)"
            }
        }
    }

    /// Weeks earned from friends: one each that counts, at most four.
    static func bonusWeeks(_ friends: [Friend]) -> Int {
        min(maxBonusWeeks, friends.filter(\.counts).count * weeksPerFriend)
    }

    /// When the trial ends, with any weeks earned from friends added.
    static func trialEnd(start: Date, bonusWeeks: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: trialDays + bonusWeeks * 7, to: calendar.startOfDay(for: start)) ?? start
    }

    static func daysLeft(until end: Date, now: Date = .now, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: end)).day ?? 0)
    }
}

/// Stand-in data for the screens until StoreKit and the proxy exist (LARD-142).
struct PlusStub: Sendable {
    var trialStart: Date
    var friends: [Plus.Friend]
    var link = "stockfit.app/j/TOMMY7"
    var inviter = "Tommy"
    var used: [(String, Int)] = [("Plan my week", 4), ("Recipes and ideas", 52), ("Scans and photos", 31), ("Food lookups", 154)]

    var usedTotal: Int { used.reduce(0) { $0 + $1.1 } }

    static func sample(now: Date = .now, calendar: Calendar = .current) -> PlusStub {
        PlusStub(trialStart: calendar.date(byAdding: .day, value: -4, to: now) ?? now,
                 friends: [Plus.Friend(name: "Anna", state: .joined(daysLogged: 3)),
                           Plus.Friend(name: "Sam", state: .joined(daysLogged: 1)),
                           Plus.Friend(name: "Chris", state: .invited)])
    }
}
