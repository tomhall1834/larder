import SwiftData
import SwiftUI

/// What's already logged for this meal today, at the top of Log food (Tommy, 08/12): each with
/// Save as a usual and Delete, and Undo for a few seconds after a delete. Replaces the Logged
/// list that sat at the bottom of Today.
struct LoggedMealSection: View {
    let meal: Meal
    @Query private var entries: [FoodLogEntry]
    @State private var deleted: FoodLogEntry?
    @Environment(\.modelContext) private var context
    @Environment(HealthModel.self) private var health
    @Environment(HouseholdStore.self) private var store
    @Query private var usuals: [Usual]

    /// Nil for today.
    private let pastDay: Date?

    init(meal: Meal, day: Date = .now) {
        self.meal = meal
        pastDay = Calendar.current.isDateInToday(day) ? nil : day
        let range = FoodLogDay.range(for: day)
        let start = range.lowerBound, end = range.upperBound, raw = meal.rawValue
        _entries = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start && $0.loggedAt < end && $0.meal == raw },
                         sort: \.loggedAt)
    }

    var body: some View {
        if !entries.isEmpty || deleted != nil {
            VStack(alignment: .leading, spacing: 8) {
                AdaptiveStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(pastDay.map { "LOGGED \($0.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Locale(identifier: "en_GB"))).uppercased())" } ?? "LOGGED TODAY")
                        .font(.dm(.caption).weight(.semibold))
                        .tracking(0.5)
                        .foregroundStyle(.muted)
                    Spacer(minLength: 8)
                    if !entries.isEmpty {
                        Text("\(entries.reduce(0) { $0 + $1.kcal }.formatted()) kcal")
                            .font(.dm(.caption).weight(.semibold).monospacedDigit())
                            .foregroundStyle(.muted)
                    }
                }
                if !entries.isEmpty {
                    VStack(spacing: 0) {
                        let groups = LoggedGroups.group(entries)
                        ForEach(groups, id: \.first!.id) { group in
                            row(group)
                            if group.first?.id != groups.last?.first?.id { Rectangle().fill(Color.linesoft).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .styleCCard(padding: 0)
                }
                if let deleted { deletedLine(deleted) }
            }
        }
    }

    /// The same thing logged more than once is one line, with − and + (Tommy, 08/12).
    private func row(_ group: [FoodLogEntry]) -> some View {
        let entry = group[0]
        let total = group.reduce(0) { $0 + $1.kcal }
        // Name and source on the left with the room they need; kcal over − and + on the right.
        let detail = group.count > 1 ? "\(entry.kcal.formatted()) kcal each"
            : [entry.source, entry.confidence.map { "\($0) confidence" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 10) {
            if let photo = entry.photoJPEG { MealThumbnail(data: photo) }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(total.formatted()) kcal")
                    .font(.dm(.subheadline).monospacedDigit().weight(.semibold))
                    .foregroundStyle(.ink)
                    .lineLimit(1)
                    .fixedSize()
                if entry.photoJPEG == nil {
                    QuantityStepper(count: Binding(get: { group.count }, set: { change(group, to: $0) }),
                                    range: 0...20, name: entry.name, compact: true)
                }
            }
            Menu {
                actions(entry)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.muted)
                    .frame(width: 32, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .contextMenu { actions(entry) }
        .accessibilityAction(named: "Delete") { delete(entry) }
        .accessibilityAction(named: "One more") { change(group, to: group.count + 1) }
    }

    /// + logs another now, like the last; − takes the latest back (with Undo when it was the last one).
    private func change(_ group: [FoodLogEntry], to count: Int) {
        guard let latest = group.max(by: { $0.loggedAt < $1.loggedAt }) else { return }
        if count > group.count {
            let more = latest.copy()
            more.loggedAt = pastDay.map { _ in latest.loggedAt.addingTimeInterval(60) } ?? .now
            more.photoJPEG = nil
            withLarderAnimation { context.insert(more) }
            do { try context.save() } catch { context.rollback(); return }
            Task { _ = await health.save(more) }
            takeOne(like: more)
        } else if count < group.count {
            delete(latest)
        }
    }

    /// The larder side of + and −: only for things from the cupboard, and only if they're in.
    private func larderItem(_ entry: FoodLogEntry) -> LoggedFoodLarder.Item? {
        // A usual saved from a cooked recipe is a meal, not a thing in the larder.
        if usuals.contains(where: { $0.name == entry.name && $0.recipeID != nil }) { return nil }
        return LoggedFoodLarder.item(entry)
    }

    private func takeOne(like entry: FoodLogEntry) {
        guard let item = larderItem(entry) else { return }
        let changes = LoggedFoodLarder.oneMore(item, pantry: store.pantry)
        if !changes.isEmpty { try? store.cooked(changes: changes, planEntry: nil) }
    }

    private func putBack(_ entry: FoodLogEntry) {
        guard let item = larderItem(entry), let back = LoggedFoodLarder.putBack(item, pantry: store.pantry) else { return }
        try? store.restore([back])
    }

    @ViewBuilder
    private func actions(_ entry: FoodLogEntry) -> some View {
        if entry.source != UsualBook.logSource {
            Button("Save as a usual", systemImage: "star") { saveAsUsual(entry) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
    }

    private func deletedLine(_ entry: FoodLogEntry) -> some View {
        HStack {
            Text("Deleted \(entry.name).")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .lineLimit(2)
            Spacer()
            Button("Undo") { undoDelete() }
                .font(.dm(.subheadline).weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
        .task(id: ObjectIdentifier(entry)) {
            try? await Task.sleep(for: .seconds(8))
            if deleted === entry { withLarderAnimation { deleted = nil } }
        }
    }

    private func delete(_ entry: FoodLogEntry) {
        let healthID = entry.healthID
        let copy = entry.copy()
        withLarderAnimation { context.delete(entry) }
        do { try context.save() } catch { context.rollback(); return }
        putBack(copy)
        deleted = copy
        Task { await health.remove(healthID: healthID) }
    }

    private func undoDelete() {
        guard let entry = deleted else { return }
        deleted = nil
        context.insert(entry)
        do { try context.save() } catch { context.rollback(); return }
        Task { _ = await health.save(entry) }
        takeOne(like: entry)
    }

    private func saveAsUsual(_ entry: FoodLogEntry) {
        let usuals = (try? context.fetch(FetchDescriptor<Usual>())) ?? []
        if let usual = UsualBook.save(entry: entry, into: usuals) { context.insert(usual) }
        try? context.save()
    }
}

/// Groups today's entries for a meal: the same name, calories and amount together, in the order
/// first logged. Photo estimates stay on their own. Pure, so it's tested.
enum LoggedGroups {
    static func group(_ entries: [FoodLogEntry]) -> [[FoodLogEntry]] {
        var order: [String] = []
        var groups: [String: [FoodLogEntry]] = [:]
        for entry in entries.sorted(by: { $0.loggedAt < $1.loggedAt }) {
            let key = entry.photoJPEG != nil || entry.confidence != nil ? entry.healthID
                : [entry.name.lowercased(), String(entry.kcal), entry.amount ?? ""].joined(separator: "|")
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(entry)
        }
        return order.compactMap { groups[$0] }
    }
}
