import AppIntents
import SwiftUI
import WidgetKit

// Home Screen and Lock Screen widgets (Tommy, 10/12): the next meal, today's plan with Log and
// Ate as planned, calories left, and a Log food button. They read `TodaySnapshot` from the App
// Group; builds without the App Group (free signing) get the buttons-only version.

struct TodayEntry: TimelineEntry {
    let date: Date
    /// Nil without the App Group, or before the app has written today's.
    let snapshot: TodaySnapshot?
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, snapshot: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let saved = TodaySnapshot.load()
        completion(TodayEntry(date: .now, snapshot: context.isPreview ? saved ?? .sample : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date.now
        let saved = TodaySnapshot.load()
        let dates = [now] + (saved?.refreshDates(after: now) ?? [])
        // Yesterday's snapshot isn't shown: the buttons show until the app writes today's.
        let entries = dates.map { date in TodayEntry(date: date, snapshot: saved.flatMap { $0.isFor(date) ? $0 : nil }) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: Widgets

struct NextMealWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextMealWidget", provider: TodayProvider()) { entry in
            NextMealView(entry: entry).containerBackground(Color.surface, for: .widget)
        }
        .configurationDisplayName("Next meal")
        .description("Your next planned meal. Tap to log it.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayPlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayPlanWidget", provider: TodayProvider()) { entry in
            TodayPlanView(entry: entry).containerBackground(Color.surface, for: .widget)
        }
        .configurationDisplayName("Today's plan")
        .description("Today's meals and calories left, with Log and Ate as planned.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct CaloriesLeftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CaloriesLeftWidget", provider: TodayProvider()) { entry in
            CaloriesView(entry: entry).containerBackground(Color.surface, for: .widget)
        }
        .configurationDisplayName("Calories left")
        .description("Today's calories against your target.")
        .supportedFamilies([.accessoryCircular, .systemSmall])
    }
}

/// Works on every build: opens Log food.
struct LogFoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LogFoodWidget", provider: TodayProvider()) { _ in
            LogFoodButtonView().containerBackground(Color.surface, for: .widget)
        }
        .configurationDisplayName("Log food")
        .description("Opens Log food for the meal it's time for.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

// MARK: Next meal

struct NextMealView: View {
    let entry: TodayEntry
    /// For previews, which can't set the widget family.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        let next = entry.snapshot?.next(at: entry.date)
        Group {
            switch family {
            case .accessoryInline:
                if let next { Text("\(next.name): \(next.title ?? "")") } else { Text("Stockfit: log food") }
            case .accessoryRectangular:
                rectangular(next)
            default:
                small(next)
            }
        }
        .widgetURL(next.map { StockfitLink.log($0.slot) } ?? StockfitLink.logFood)
    }

    private func rectangular(_ next: TodaySnapshot.Meal?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let next {
                Text("Next · \(next.name)\(next.time.map { " " + $0.formatted(date: .omitted, time: .shortened) } ?? "")")
                    .font(.caption).widgetAccentable()
                Text(next.title ?? "").font(.headline).lineLimit(2)
            } else if let calories = entry.snapshot?.calorieText {
                Text("Today").font(.caption).widgetAccentable()
                Text(calories).font(.headline)
            } else {
                Label("Log food", systemImage: "plus.circle").font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func small(_ next: TodaySnapshot.Meal?) -> some View {
        if let next {
            VStack(alignment: .leading, spacing: 4) {
                Text("NEXT · \(next.name.uppercased())").font(.caption2.weight(.semibold)).foregroundStyle(Color.accenttext)
                Text(next.title ?? "").font(.headline).foregroundStyle(Color.ink).lineLimit(3)
                Spacer(minLength: 0)
                Text([next.kcal.map { "\($0.formatted()) kcal" }, next.time.map { $0.formatted(date: .omitted, time: .shortened) }]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let snapshot = entry.snapshot {
            VStack(alignment: .leading, spacing: 4) {
                Text("TODAY").font(.caption2.weight(.semibold)).foregroundStyle(Color.accenttext)
                Text(snapshot.meals.contains { $0.title != nil } ? "Planned meals logged" : "Nothing planned")
                    .font(.headline).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if let calories = snapshot.calorieText { Text(calories).font(.caption).foregroundStyle(Color.muted) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            LogFoodButtonView()
        }
    }
}

// MARK: Today's plan

struct TodayPlanView: View {
    let entry: TodayEntry
    /// For previews, which can't set the widget family.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    private var large: Bool { family == .systemLarge }

    var body: some View {
        if let snapshot = entry.snapshot {
            VStack(alignment: .leading, spacing: large ? 10 : 6) {
                header(snapshot)
                ForEach(snapshot.meals) { meal in
                    if large { largeRow(meal) } else { compactRow(meal) }
                }
                if large {
                    snackRow(snapshot)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            launcher
        }
    }

    private func header(_ snapshot: TodaySnapshot) -> some View {
        HStack(spacing: 10) {
            if large, snapshot.targetKcal != nil {
                Gauge(value: snapshot.ringFraction) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(Color.accent)
                    .scaleEffect(0.7)
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
            }
            Text("Today").font(.headline).foregroundStyle(Color.ink)
            Spacer(minLength: 4)
            if let calories = snapshot.calorieText {
                Text(calories).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accenttext)
            }
        }
    }

    private func compactRow(_ meal: TodaySnapshot.Meal) -> some View {
        Link(destination: StockfitLink.log(meal.slot)) {
            HStack(spacing: 8) {
                tick(meal)
                VStack(alignment: .leading, spacing: 0) {
                    Text(meal.name).font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                    Text(meal.shownTitle ?? "Nothing planned").font(.subheadline)
                        .foregroundStyle(meal.shownTitle == nil ? Color.muted : Color.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let kcal = meal.shownKcal { Text("\(kcal.formatted()) kcal").font(.caption).foregroundStyle(Color.muted) }
            }
        }
        .accessibilityLabel(rowLabel(meal))
    }

    private func largeRow(_ meal: TodaySnapshot.Meal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                tick(meal)
                VStack(alignment: .leading, spacing: 0) {
                    Text([meal.name, meal.time.map { $0.formatted(date: .omitted, time: .shortened) }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
                    Text(meal.shownTitle ?? "Nothing planned").font(.subheadline.weight(.semibold))
                        .foregroundStyle(meal.shownTitle == nil ? Color.muted : Color.ink).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let kcal = meal.shownKcal { Text("\(kcal.formatted()) kcal").font(.caption).foregroundStyle(Color.muted) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(rowLabel(meal))
            if !meal.logged {
                HStack(spacing: 8) {
                    if let id = meal.entryID {
                        Button(intent: LogPlannedMealIntent(entry: id)) {
                            Text("Ate as planned").frame(maxWidth: .infinity, minHeight: 28)
                        }
                        .buttonStyle(.plain)
                        .background(Color.accent, in: .capsule)
                        .foregroundStyle(Color.onaccent)
                        .accessibilityLabel("Ate \(meal.title ?? meal.slot) as planned")
                    }
                    logLink(meal.slot, label: meal.entryID == nil ? "Log \(meal.slot)" : "Log")
                }
                .font(.caption.weight(.semibold))
                .padding(.leading, 28)
            }
        }
    }

    /// Snacks aren't planned: what's been logged, and a button for another (Tommy, 16/12).
    private func snackRow(_ snapshot: TodaySnapshot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: snapshot.snacks == nil ? "plus.circle" : "checkmark.circle.fill")
                .foregroundStyle(Color.accent).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Snack").font(snapshot.snacks == nil ? .subheadline : .caption2.weight(.semibold))
                    .foregroundStyle(snapshot.snacks == nil ? Color.ink : Color.muted)
                if let snacks = snapshot.snacks {
                    Text([snacks, snapshot.snackKcal.map { "\($0.formatted()) kcal" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Color.ink).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            logLink("snack", label: "Log snack").font(.caption.weight(.semibold)).frame(width: 110)
        }
    }

    private func rowLabel(_ meal: TodaySnapshot.Meal) -> String {
        let what = meal.shownTitle ?? "nothing planned"
        let kcal = meal.shownKcal.map { ", \($0.formatted()) kcal" } ?? ""
        return "\(meal.name): \(what)\(kcal)\(meal.logged ? ", logged" : "")"
    }

    private func tick(_ meal: TodaySnapshot.Meal) -> some View {
        Image(systemName: meal.logged ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(meal.logged ? Color.accent : Color.linestrong)
            .frame(width: 20)
            .accessibilityHidden(true)
    }

    private func logLink(_ meal: String, label: String) -> some View {
        Link(destination: StockfitLink.log(meal)) {
            Text(label).frame(maxWidth: .infinity, minHeight: 28)
                .background(Color.accenttint, in: .capsule)
                .foregroundStyle(Color.accenttext)
        }
    }

    /// Without the App Group: a Log button for each meal.
    private var launcher: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Log food").font(.headline).foregroundStyle(Color.ink)
            let meals = ["breakfast", "lunch", "dinner", "snack"]
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { ForEach(meals.prefix(2), id: \.self) { logLink($0, label: $0.prefix(1).uppercased() + $0.dropFirst()) } }
                GridRow { ForEach(meals.suffix(2), id: \.self) { logLink($0, label: $0.prefix(1).uppercased() + $0.dropFirst()) } }
            }
            .font(.subheadline.weight(.semibold))
            if large {
                Spacer(minLength: 0)
                Link(destination: StockfitLink.today) {
                    Text("Open today's plan").font(.subheadline).foregroundStyle(Color.accenttext)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: Calories left

struct CaloriesView: View {
    let entry: TodayEntry
    /// For previews, which can't set the widget family.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        if let snapshot = entry.snapshot, let remaining = snapshot.remainingKcal {
            Group {
                if family == .accessoryCircular {
                    Gauge(value: snapshot.ringFraction) {
                        Text("kcal")
                    } currentValueLabel: {
                        Text(abs(remaining).formatted()).minimumScaleFactor(0.5)
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Gauge(value: snapshot.ringFraction) { EmptyView() }
                            .gaugeStyle(.accessoryCircularCapacity)
                            .tint(Color.accent)
                            .accessibilityHidden(true)
                        Spacer(minLength: 0)
                        Text(abs(remaining).formatted()).font(.title.weight(.semibold)).foregroundStyle(Color.ink)
                        Text(remaining >= 0 ? "kcal left today" : "kcal above target").font(.caption).foregroundStyle(Color.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(snapshot.calorieText ?? "")
            .widgetURL(StockfitLink.today)
        } else {
            LogFoodButtonView()
        }
    }
}

// MARK: Log food

struct LogFoodButtonView: View {
    /// For previews, which can't set the widget family.
    var familyOverride: WidgetFamily?
    @Environment(\.widgetFamily) private var environmentFamily
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "fork.knife").font(.title3)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "plus.circle.fill").font(.largeTitle).foregroundStyle(Color.accent)
                    Spacer(minLength: 0)
                    Text("Log food").font(.headline).foregroundStyle(Color.ink)
                    Text("Stockfit").font(.caption).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Log food")
        .widgetURL(StockfitLink.logFood)
    }
}

// MARK: Sample data and previews

extension TodaySnapshot {
    static var sample: TodaySnapshot {
        let today = Calendar.current.startOfDay(for: .now)
        func at(_ hour: Int) -> Date { today.addingTimeInterval(Double(hour) * 3600) }
        return TodaySnapshot(day: today, meals: [
            Meal(slot: "breakfast", title: "Banana and peanut butter overnight oats", kcal: 420, time: at(8), entryID: "A", logged: true,
                 ate: "Porridge & banana, Flat white", ateKcal: 490),
            Meal(slot: "lunch", title: "Chicken Caesar salad", kcal: 430, time: at(13), entryID: "B", logged: false),
            Meal(slot: "dinner", title: "Chicken fajitas", kcal: 560, time: at(19), entryID: "C", logged: false),
        ], targetKcal: 2000, eatenKcal: 640, snacks: "Apple", snackKcal: 150)
    }
}

private struct WidgetPreview<Content: View>: View {
    let width: CGFloat, height: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        content
            .padding(16)
            .frame(width: width, height: height)
            .background(Color.surface, in: .rect(cornerRadius: 22))
    }
}

private let sampleEntry = TodayEntry(date: Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600), snapshot: .sample)
private let launcherEntry = TodayEntry(date: .now, snapshot: nil)

#Preview("Widgets · light") {
    ScrollView {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                WidgetPreview(width: 170, height: 170) { NextMealView(entry: sampleEntry, familyOverride: .systemSmall) }
                WidgetPreview(width: 170, height: 170) { CaloriesView(entry: sampleEntry, familyOverride: .systemSmall) }
            }
            WidgetPreview(width: 364, height: 170) { TodayPlanView(entry: sampleEntry, familyOverride: .systemMedium) }
            WidgetPreview(width: 364, height: 382) { TodayPlanView(entry: sampleEntry, familyOverride: .systemLarge) }
        }
        .padding()
    }
    .background(Color.bg)
    .preferredColorScheme(.light)
}

#Preview("Widgets · dark") {
    ScrollView {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                WidgetPreview(width: 170, height: 170) { NextMealView(entry: sampleEntry, familyOverride: .systemSmall) }
                WidgetPreview(width: 170, height: 170) { CaloriesView(entry: sampleEntry, familyOverride: .systemSmall) }
            }
            WidgetPreview(width: 364, height: 170) { TodayPlanView(entry: sampleEntry, familyOverride: .systemMedium) }
            WidgetPreview(width: 364, height: 382) { TodayPlanView(entry: sampleEntry, familyOverride: .systemLarge) }
        }
        .padding()
    }
    .background(Color.bg)
    .preferredColorScheme(.dark)
}

#Preview("Widgets · free signing, buttons only") {
    VStack(spacing: 16) {
        WidgetPreview(width: 170, height: 170) { NextMealView(entry: launcherEntry, familyOverride: .systemSmall) }
        WidgetPreview(width: 364, height: 170) { TodayPlanView(entry: launcherEntry, familyOverride: .systemMedium) }
    }
    .padding()
    .background(Color.bg)
}
