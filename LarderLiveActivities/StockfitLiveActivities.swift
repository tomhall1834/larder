import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The Lock Screen and Dynamic Island layouts for Stockfit's Live Activities (LARD-146 to LARD-150).
/// On an unfolded iPhone Duo the island sits in the vertical bar, so the compact views stay short.
@main
struct StockfitLiveActivities: WidgetBundle {
    var body: some Widget {
        StockfitActivityWidget()
        // Home Screen and Lock Screen widgets (Tommy, 10/12).
        NextMealWidget()
        TodayPlanWidget()
        CaloriesLeftWidget()
        LogFoodWidget()
    }
}

struct StockfitActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StockfitActivity.self) { context in
            LockScreenView(kind: context.attributes.kind, key: context.attributes.key,
                           info: context.attributes.info, state: context.state)
                .activityBackgroundTint(Color.band)
                .activitySystemActionForegroundColor(Color.onband)
                .widgetURL(Self.link(for: context.attributes, state: context.state))
        } dynamicIsland: { context in
            let kind = context.attributes.kind
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: kind.symbol)
                        .font(.title2)
                        .foregroundStyle(Color.accent)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Lead(kind: kind, state: state)
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Color.onband)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title).font(.headline).lineLimit(1)
                        Text(state.detail).font(.caption).foregroundStyle(Color.onband.opacity(0.7)).lineLimit(1)
                    }
                    .foregroundStyle(Color.onband)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Actions(kind: kind, key: context.attributes.key, info: context.attributes.info, state: state)
                }
            } compactLeading: {
                Image(systemName: kind.symbol)
                    .foregroundStyle(Color.accent)
                    .accessibilityLabel(state.title)
            } compactTrailing: {
                Lead(kind: kind, state: state, short: true)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Color.onband)
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: kind.symbol)
                    .foregroundStyle(Color.accent)
                    .accessibilityLabel(state.title)
            }
            .widgetURL(Self.link(for: context.attributes, state: state))
            .keylineTint(Color.accent)
        }
    }

    static func link(for attributes: StockfitActivity, state: StockfitActivity.ContentState) -> URL {
        switch attributes.kind {
        case .timer: StockfitLink.recipeTimers
        case .workout: StockfitLink.fitness
        case .meal: StockfitLink.logMeal(attributes.key)
        case .water: StockfitLink.today
        case .shopping: StockfitLink.shopping
        }
    }
}

extension StockfitActivity.Kind {
    var symbol: String {
        switch self {
        case .timer: "timer"
        case .workout: "figure.run"
        case .meal: "fork.knife"
        case .water: "drop.fill"
        case .shopping: "cart"
        }
    }
}

/// The figure that matters most: time left, time since, kcal, water or items left.
private struct Lead: View {
    let kind: StockfitActivity.Kind
    let state: StockfitActivity.ContentState
    var short = false

    var body: some View {
        switch kind {
        case .timer:
            if state.finished {
                Text("Done")
            } else if let left = state.pausedLeft {
                Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
            } else if let end = state.endsAt {
                Text(timerInterval: Date.now...max(end, .now), countsDown: true)
                    .multilineTextAlignment(.trailing)
            }
        case .workout:
            if let start = state.startedAt {
                Text(start, style: .timer).multilineTextAlignment(.trailing)
            } else {
                Text(short ? "Today" : state.detail)
            }
        case .meal, .water, .shopping:
            if let progress = state.progress, short {
                ProgressView(value: progress).progressViewStyle(.circular).tint(Color.accent)
            } else {
                Text(state.value ?? "")
            }
        }
    }
}

/// The buttons under an activity.
private struct Actions: View {
    let kind: StockfitActivity.Kind
    let key: String
    let info: String
    let state: StockfitActivity.ContentState

    var body: some View {
        HStack(spacing: 8) {
            switch kind {
            case .water:
                ForEach([250, 500, 750], id: \.self) { ml in
                    Button(intent: AddWaterIntent(ml: ml)) { Text("+\(ml) ml").frame(maxWidth: .infinity) }
                        .tint(Color.accent)
                }
            case .shopping:
                if let id = state.nextID, let next = state.next {
                    Button(intent: GotShoppingItemIntent(item: id)) {
                        Label("Got \(next)", systemImage: "checkmark").lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .tint(Color.accent)
                }
            case .workout:
                Link(destination: StockfitLink.startSession) {
                    Text("Start").frame(maxWidth: .infinity, minHeight: 34)
                        .background(Color.accent, in: .capsule)
                        .foregroundStyle(Color.onaccent)
                }
                Button(intent: WorkoutDoneIntent(day: key, kind: info)) { Text("Done").frame(maxWidth: .infinity) }
                    .tint(Color.onband.opacity(0.3))
            case .meal:
                Link(destination: StockfitLink.logMeal(key)) {
                    Text("Log it").frame(maxWidth: .infinity, minHeight: 34)
                        .background(Color.accent, in: .capsule)
                        .foregroundStyle(Color.onaccent)
                }
            case .timer:
                EmptyView()
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.borderedProminent)
    }
}

/// The Lock Screen banner: the band's navy, as the app's title band.
private struct LockScreenView: View {
    let kind: StockfitActivity.Kind
    let key: String
    let info: String
    let state: StockfitActivity.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.title2)
                    .foregroundStyle(Color.accent)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.headline).lineLimit(1)
                    Text(state.detail).font(.subheadline).foregroundStyle(Color.onband.opacity(0.75)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Lead(kind: kind, state: state)
                    .font(.title2.monospacedDigit().weight(.semibold))
            }
            // The list takes the progress bar's place on a trip: the Lock Screen gives 160 pt.
            if let progress = state.progress, !showsList {
                ProgressView(value: progress).tint(Color.accent)
                    .accessibilityLabel(state.value ?? "")
            }
            if showsList, let items = state.items {
                ShoppingLines(items: items)
            } else if kind != .timer {
                Actions(kind: kind, key: key, info: info, state: state)
            }
        }
        .foregroundStyle(Color.onband)
        .padding(showsList ? 12 : 16)
    }

    private var showsList: Bool { kind == .shopping && state.items?.isEmpty == false }
}

/// More of the list on the Lock Screen (Tommy, 09/12): what's left, next first, in two columns.
/// Each one ticks off without opening the app.
private struct ShoppingLines: View {
    let items: [StockfitActivity.ShoppingLine]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                  alignment: .leading, spacing: 4) {
            ForEach(items) { item in
                Button(intent: GotShoppingItemIntent(item: item.id)) {
                    Label {
                        Text(item.name).lineLimit(1)
                    } icon: {
                        Image(systemName: "circle").foregroundStyle(Color.accent)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Got \(item.name)")
            }
        }
    }
}
