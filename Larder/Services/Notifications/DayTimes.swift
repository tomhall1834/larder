import Foundation

/// When this person usually eats and trains (Tommy, 09/12). Notifications and Live Activities
/// follow it. Kept on this phone, like the notification switches, as each person's day differs.
struct DayTimes: Codable, Equatable, Sendable {
    /// Minutes after midnight.
    var breakfast = 8 * 60
    var lunch = 13 * 60
    var dinner = 19 * 60
    var training = 18 * 60

    static let defaultsKey = "dayTimes"
    /// A planned meal that isn't logged gets its reminder this long after its time.
    static let logReminderDelay = 60
    /// Training's reminder comes this long before its time.
    static let trainingReminderLead = 60

    static func load(_ defaults: UserDefaults = .standard) -> DayTimes {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(DayTimes.self, from: $0) } ?? DayTimes()
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    func minutes(for slot: MealSlot) -> Int {
        switch slot {
        case .breakfast: breakfast
        case .lunch: lunch
        case .dinner: dinner
        }
    }

    mutating func set(_ minutes: Int, for slot: MealSlot) {
        switch slot {
        case .breakfast: breakfast = minutes
        case .lunch: lunch = minutes
        case .dinner: dinner = minutes
        }
    }

    /// The date `minutes` after midnight on `day`.
    static func date(_ minutes: Int, on day: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: calendar.startOfDay(for: day))
    }

    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}
