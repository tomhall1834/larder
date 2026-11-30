import SwiftData
import SwiftUI

/// Logs a usual in one tap: saves its entries privately, counts the use, and writes to Apple Health.
@MainActor
enum UsualLogging {
    enum Failure: Error { case notSaved }

    @discardableResult
    static func log(_ usual: Usual, meal: Meal, context: ModelContext, health: HealthModel,
                    at date: Date = .now) throws(Failure) -> [FoodLogEntry] {
        let entries = UsualBook.entries(for: usual, meal: meal, at: date)
        entries.forEach(context.insert)
        UsualBook.markLogged(usual, at: date)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw .notSaved
        }
        Task {
            for entry in entries { _ = await health.save(entry) }
        }
        return entries
    }
}

/// A rounded "Name  kcal" chip, as in the Log food design.
struct UsualChip: View {
    let usual: Usual
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(usual.name).foregroundStyle(.ink)
                Text(usual.kcal.formatted()).font(.caption.monospacedDigit()).foregroundStyle(.muted)
            }
            .font(.subheadline)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(Color.surface, in: .capsule)
            .overlay(Capsule().strokeBorder(Color.line))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Log \(usual.name), \(usual.kcal) kcal")
    }
}
