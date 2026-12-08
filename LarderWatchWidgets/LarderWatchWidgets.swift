import SwiftUI
import WidgetKit

/// Complications: calories left, and today's session. They read the glance the Watch app keeps
/// in the App Group, and refresh at midnight so yesterday's numbers never show as today's.
struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: WatchGlance?

    /// Nil when there's nothing current to show.
    var current: WatchGlance? {
        guard let glance, glance.isCurrent(now: date) else { return nil }
        return glance
    }
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry {
        GlanceEntry(date: .now, glance: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: .now, glance: context.isPreview ? .sample : GlanceStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date.now
        let glance = GlanceStore.load()
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        // A second entry at midnight shows "open Larder" until the iPhone sends the new day.
        completion(Timeline(entries: [GlanceEntry(date: now, glance: glance), GlanceEntry(date: midnight, glance: glance)],
                            policy: .never))
    }
}

struct GlanceComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryCorner: corner
        default: inline
        }
    }

    private var remainingText: String {
        guard let remaining = entry.current?.remainingKcal else { return "–" }
        return abs(remaining).formatted(.number.notation(.compactName))
    }

    private var circular: some View {
        Gauge(value: entry.current?.ringFraction ?? 0) {
            Text("kcal")
        } currentValueLabel: {
            Text(remainingText).monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(Color.accent)
        .accessibilityLabel(entry.current?.calorieText ?? "Open Stockfit on your iPhone")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let glance = entry.current {
                Text(glance.calorieText ?? "No calorie goal yet")
                    .font(.headline)
                    .widgetAccentable()
                if let session = glance.session {
                    Text(session.shortTitle)
                    Text(status(glance))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Larder").font(.headline).widgetAccentable()
                Text("Open Stockfit on your iPhone")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var corner: some View {
        Text(remainingText)
            .monospacedDigit()
            .widgetLabel {
                Gauge(value: entry.current?.ringFraction ?? 0) { Text("kcal") }
                    .tint(Color.accent)
            }
            .accessibilityLabel(entry.current?.calorieText ?? "Open Stockfit on your iPhone")
    }

    /// Inline slots are narrow, so it falls back to shorter text: "860 left · Brisk walk", then "860 kcal left".
    @ViewBuilder
    private var inline: some View {
        if let glance = entry.current {
            let session = glance.session.map { $0.isRest ? "Rest day" : $0.shortTitle }
            let short = glance.remainingKcal.map { $0 >= 0 ? "\($0.formatted()) left" : "\((-$0).formatted()) over" }
            ViewThatFits {
                Text([glance.calorieText, session].compactMap { $0 }.joined(separator: " · "))
                Text([short, session].compactMap { $0 }.joined(separator: " · "))
                Text(glance.calorieText ?? session ?? "Larder")
            }
        } else {
            Text("Stockfit: open on iPhone")
        }
    }

    private func status(_ glance: WatchGlance) -> String {
        switch glance.status {
        case .done: "Done"
        case .rest: "Rest day"
        case .toDo: "\(glance.session?.minutes ?? 0) min"
        }
    }
}

struct LarderGlanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LarderGlance", provider: GlanceProvider()) { entry in
            GlanceComplicationView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Larder")
        .description("Calories left today and today's workout.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct LarderWatchWidgets: WidgetBundle {
    var body: some Widget {
        LarderGlanceWidget()
    }
}

extension WatchGlance {
    static var sample: WatchGlance {
        WatchGlance(day: Calendar.current.startOfDay(for: .now), targetKcal: 1890, eatenKcal: 490,
                    session: .walk, status: .toDo, week: 3, sentAt: .now)
    }
}

#Preview("Rectangular", as: .accessoryRectangular) {
    LarderGlanceWidget()
} timeline: {
    GlanceEntry(date: .now, glance: .sample)
    GlanceEntry(date: .now, glance: nil)
}

#Preview("Circular", as: .accessoryCircular) {
    LarderGlanceWidget()
} timeline: {
    GlanceEntry(date: .now, glance: .sample)
}
