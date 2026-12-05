import Foundation

/// Short use-by wording: "Use by tomorrow", "2 days". Pure, so it's tested.
enum KitchenText {
    static func useSoonLabel(_ useBy: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let useBy else { return "No date" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: useBy)).day ?? 0
        switch days {
        case ..<0: return "Past its date"
        case 0: return "Use by today"
        case 1: return "Use by tomorrow"
        default: return UseByLabel.text(useBy: useBy, addedAt: now, location: .fridge, now: now, calendar: calendar)
        }
    }
}
