import SwiftData
import SwiftUI

/// Logs a usual in one tap: saves its entries privately, counts the use, and writes to Apple Health.
@MainActor
enum UsualLogging {
    enum Failure: Error { case notSaved }

    @discardableResult
    static func log(_ usual: Usual, meal: Meal, context: ModelContext, health: HealthModel,
                    at date: Date = .now, count: Int = 1) throws(Failure) -> [FoodLogEntry] {
        // One entry each, so Log food can group them and take one back (Tommy, 08/12).
        let entries = (0..<max(1, count)).flatMap { _ in UsualBook.entries(for: usual, meal: meal, at: date) }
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

    /// Takes what a usual used out of the larder, where the amounts compare (a 150 g pot from a
    /// 500 g tub). Returns the items as they were, for Undo. Nothing changes if nothing matches.
    @discardableResult
    static func takeFromLarder(_ usual: Usual, store: HouseholdStore, count: Int = 1) -> [PantryItem] {
        let items = LoggedFoodLarder.items(usual).map { item in
            var item = item
            item.quantity *= Double(max(1, count))
            return item
        }
        let changes = LoggedFoodLarder.changes(for: items, pantry: store.pantry)
            .filter { !$0.needsCheck && $0.action != .keep }
        guard !changes.isEmpty, (try? store.cooked(changes: changes, planEntry: nil)) != nil else { return [] }
        return changes.map(\.item)
    }
}

/// A rounded "Name  kcal" chip, as in the Log food design.
struct UsualChip: View {
    let usual: Usual
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes a chip becomes a full-width card, so the whole name shows.
        let large = typeSize.isAccessibilitySize
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: action) {
            AdaptiveStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(usual.name).foregroundStyle(.ink)
                Text(large ? "\(usual.kcal.formatted()) kcal" : usual.kcal.formatted())
                    .font(.dm(.caption).monospacedDigit()).foregroundStyle(.muted)
            }
            .font(.dm(.subheadline))
            .lineLimit(large ? nil : 1)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, large ? 16 : 12)
            .padding(.vertical, large ? 10 : 0)
            .frame(maxWidth: large ? .infinity : nil, minHeight: 44, alignment: .leading)
            .background(Color.surface, in: shape)
            .overlay(shape.strokeBorder(Color.line))
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Log \(usual.name), \(usual.kcal) kcal")
    }
}
