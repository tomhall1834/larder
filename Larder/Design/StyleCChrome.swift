import SwiftUI

// Style C chrome (LARD-135, canvas page "Larder in style C"): a navy title band at the top of each
// tab, a row of quick actions above the tab bar, and five tabs with Today in the centre, biggest.

// MARK: Title band

/// The tab's title in the display serif on the navy band, with one line under it.
struct TitleBand: View {
    let title: String
    var subtitle: String?
    /// Buttons on the right of the band, e.g. Today's ‹ › for past days.
    var trailing: AnyView?

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            heading
            if let trailing { trailing }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Color.band.ignoresSafeArea(edges: [.top, .horizontal]))
        // The band never takes over the screen at the largest text sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.larderTitle)
                .foregroundStyle(Color.onband)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.dm(.subheadline))
                    .foregroundStyle(Color.onband)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Pins the style C title band above the screen's content.
    func titleBand(_ title: String, subtitle: String? = nil) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { TitleBand(title: title, subtitle: subtitle) }
    }

    /// The band with buttons on its right.
    func titleBand<Trailing: View>(_ title: String, subtitle: String? = nil,
                                   @ViewBuilder trailing: () -> Trailing) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { TitleBand(title: title, subtitle: subtitle, trailing: AnyView(trailing())) }
    }
}

// MARK: Quick actions

/// The actions in the bar above the tab bar. Each tab's screen handles its own.
enum QuickAction: String, Sendable {
    case logFood, snack, water
    case planWeek, batch
    case scan, addItem, cook
    case sendToReminders, addToList
    case startSession, rebuild
    /// Not in the bar: opens the goal in Settings, its one home (LARD-137).
    case editGoal
    /// Not in the bar: tonight's dinner with Cooked it open, from a notification (LARD-139).
    case cookedIt

    var title: String {
        switch self {
        case .logFood: "Log food"
        case .snack: "Snack"
        case .water: "Water"
        case .planWeek: "Plan week"
        case .batch: "Batch"
        case .scan: "Scan"
        case .addItem: "Add"
        case .cook: "Cook?"
        case .sendToReminders: "Send to Reminders"
        case .addToList: "Add item"
        case .startSession: "Start session"
        case .rebuild: "Rebuild"
        case .editGoal: "Your goal"
        case .cookedIt: "Log it"
        }
    }

    var symbol: String {
        switch self {
        case .logFood, .addItem, .addToList: "plus"
        case .snack: "cup.and.saucer"
        case .water: "drop"
        case .planWeek: "wand.and.stars"
        case .batch: "frying.pan"
        case .scan: "camera.viewfinder"
        case .cook: "fork.knife"
        case .sendToReminders: "checklist"
        case .startSession: "figure.run"
        case .rebuild: "arrow.triangle.2.circlepath"
        case .editGoal: "target"
        case .cookedIt: "checkmark.circle"
        }
    }

    var hint: String {
        switch self {
        case .logFood: "Log something you ate"
        case .snack: "Log a snack or a drink"
        case .water: "Log a glass of water"
        case .planWeek: "Drafts the week's meals for you to check"
        case .batch: "Plan a loaf, a pot of soup or a tray bake"
        case .scan: "Scan a shelf, a barcode or a meal"
        case .addItem: "Add something to the larder by hand"
        case .cook: "Ideas for what you can cook from the larder"
        case .sendToReminders: "Puts the shopping list in Reminders"
        case .addToList: "Adds something to the shopping list"
        case .startSession: "Opens today's training session"
        case .rebuild: "Builds the training plan again"
        case .editGoal: "Opens your goal in Settings"
        case .cookedIt: "Marks tonight's dinner cooked"
        }
    }
}

/// Which quick action was tapped last. A tab's screen watches `request` and acts on its own ones.
@MainActor
@Observable
final class QuickActions {
    struct Request: Equatable {
        let action: QuickAction
        let id = UUID()
    }

    private(set) var request: Request?

    func send(_ action: QuickAction) { request = Request(action: action) }

    /// Hands the waiting action to the screen that handles it, once. A screen that wasn't built yet
    /// (a tab opened for the first time) takes it when it appears.
    func take(_ actions: Set<QuickAction>) -> QuickAction? {
        guard let request, actions.contains(request.action) else { return nil }
        self.request = nil
        return request.action
    }
}

extension View {
    /// Runs `perform` when one of this screen's quick actions is tapped.
    func onQuickAction(_ actions: Set<QuickAction>, perform: @escaping (QuickAction) -> Void) -> some View {
        modifier(QuickActionReceiver(actions: actions, perform: perform))
    }
}

private struct QuickActionReceiver: ViewModifier {
    @Environment(QuickActions.self) private var quick
    let actions: Set<QuickAction>
    let perform: (QuickAction) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: quick.request) { _, _ in
                if let action = quick.take(actions) { perform(action) }
            }
            .onAppear {
                if let action = quick.take(actions) { perform(action) }
            }
    }
}

/// The row of buttons above the tab bar: the first is the main one, in red.
struct QuickActionBar: View {
    let actions: [QuickAction]
    let send: (QuickAction) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                Button { Feedback.play(.tap); send(action) } label: {
                    Label(action.title, systemImage: action.symbol)
                        .font(.dm(.subheadline).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(index == 0 ? Color.onaccent : Color.accenttext)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(index == 0 ? Color.accent : Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
                        .overlay {
                            if index > 0 {
                                RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.linestrong, lineWidth: StyleC.border)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHint(action.hint)
            }
        }
        .padding(.horizontal, 20) // the same as the screens' content, so the edges line up
        .padding(.top, 10)
        .padding(.bottom, 8)
        // Fills the side strip the folded Duo keeps for its camera and status bar.
        .background(Color.bg.ignoresSafeArea(edges: .horizontal))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

// MARK: Tab bar

/// Five tabs: Week, Larder, Today (centre, biggest), Fitness, Settings. Folded or unfolded, they
/// stay at the bottom within thumb reach.
struct StyleCTabBar: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
    }

    static let items: [Item] = [
        Item(id: "week", title: "Week", symbol: "calendar"),
        Item(id: "larder", title: "Larder", symbol: "refrigerator"),
        Item(id: "today", title: "Today", symbol: "sun.max"),
        Item(id: "fitness", title: "Fitness", symbol: "figure.run"),
        Item(id: "settings", title: "Settings", symbol: "gearshape"),
    ]

    @Binding var selection: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Self.items) { item in
                if item.id == "today" { centre(item) } else { tab(item) }
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background {
            Color.surface
                .overlay(alignment: .top) { Rectangle().fill(Color.linestrong).frame(height: StyleC.border) }
                .ignoresSafeArea(edges: [.bottom, .horizontal])
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func tab(_ item: Item) -> some View {
        let selected = selection == item.id
        return Button { select(item.id) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .font(.system(size: 21, weight: selected ? .semibold : .regular))
                    .frame(height: 26)
                Text(item.title)
                    .font(.dm(.caption2).weight(selected ? .heavy : .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.accenttext : Color.muted)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(haptic: .none))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func centre(_ item: Item) -> some View {
        let selected = selection == item.id
        return Button { select(item.id) } label: {
            VStack(spacing: 2) {
                Image(systemName: item.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.onaccent)
                    .frame(width: 64, height: 64)
                    .background(Color.accent, in: .circle)
                    .overlay(Circle().strokeBorder(Color.bg, lineWidth: 4))
                Text(item.title)
                    .font(.dm(.caption).weight(.heavy))
                    .foregroundStyle(selected ? Color.accenttext : Color.muted)
            }
            .offset(y: -22)
            .padding(.bottom, -22)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(haptic: .none))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func select(_ id: String) {
        withAnimation(Animation.larder(reduceMotion)) { selection = id }
    }
}

// MARK: Status area

extension View {
    /// Navy under the status bar for a full-screen view with no title band (Welcome, Scan): the
    /// status text is always light (Design 09/12). Folded that's the strip across the top;
    /// unfolded, the camera column down the right.
    func navyStatusArea() -> some View { modifier(NavyStatusArea()) }
}

private struct NavyStatusArea: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                // The top inset, and the vertical bar column on whichever side the system puts it.
                ZStack {
                    Color.band.frame(height: insets.top).frame(maxHeight: .infinity, alignment: .top)
                    Color.band.frame(width: insets.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Color.band.frame(width: insets.trailing).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(width: proxy.size.width + insets.leading + insets.trailing,
                       height: proxy.size.height + insets.top + insets.bottom, alignment: .topTrailing)
                .offset(x: -insets.leading, y: -insets.top)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: Side rail

/// The five tabs down the side when the Duo is unfolded (LARD-145). Apple puts the vertical bar on
/// the trailing edge (HIG "Designing for iPhone Duo"), under the status bar and camera, so the rail
/// sits in that column on whichever edge the system reports, navy like the title band so the light
/// status bar stays readable. Week, Larder, Today and Fitness from the top, Settings at the bottom.
/// Folded, `StyleCTabBar` is used instead.
struct StyleCSideRail: View {
    @Binding var selection: String
    var edge: HorizontalEdge = .trailing
    /// The rail's whole width, the system column included (see RootView).
    var width: CGFloat = 84
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the camera reaches down the column, from its reserved region (iOS 27.1+).
    @State private var reservedTop: CGFloat = 0

    private var top: [StyleCTabBar.Item] { StyleCTabBar.items.filter { $0.id != "settings" } }
    private var bottom: [StyleCTabBar.Item] { StyleCTabBar.items.filter { $0.id == "settings" } }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(top) { item in
                if item.id == "today" { today(item) } else { tab(item) }
            }
            Spacer(minLength: 12)
            ForEach(bottom) { tab($0) }
        }
        .padding(.top, reservedTop + 12)
        .padding(.bottom, 12)
        .padding(.horizontal, 6)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            Color.band
                .overlay(alignment: edge == .trailing ? .leading : .trailing) {
                    Rectangle().fill(Color.linestrong).frame(width: StyleC.border)
                }
                .background(ReservedTopReader { reservedTop = $0 })
                .ignoresSafeArea()
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func tab(_ item: StyleCTabBar.Item) -> some View {
        let selected = selection == item.id
        return Button { select(item.id) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .font(.system(size: 21, weight: selected ? .semibold : .regular))
                    .frame(width: 52, height: 32)
                    .background(selected ? Color.onband.opacity(0.16) : Color.clear, in: .capsule)
                Text(item.title)
                    .font(.dm(.caption2).weight(selected ? .heavy : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.onband.opacity(selected ? 1 : 0.7))
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(haptic: .none))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// Today stays the big red circle, as in the bottom bar, but sits in line.
    private func today(_ item: StyleCTabBar.Item) -> some View {
        let selected = selection == item.id
        return Button { select(item.id) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.onaccent)
                    .frame(width: 52, height: 52)
                    .background(Color.accent, in: .circle)
                Text(item.title)
                    .font(.dm(.caption2).weight(.heavy))
                    .foregroundStyle(Color.onband.opacity(selected ? 1 : 0.7))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable(haptic: .none))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func select(_ id: String) {
        withAnimation(Animation.larder(reduceMotion)) { selection = id }
    }
}

// MARK: Clear of the bars

extension EnvironmentValues {
    /// The height of the quick actions and tab bar drawn over each tab (LARD-135).
    @Entry var tabBarsHeight: CGFloat = 0
}

extension View {
    /// Lets a List or Form inside a tab scroll its last row clear of the bars: they don't take the
    /// tab's safe-area inset inside a NavigationStack.
    func clearOfTabBars() -> some View { modifier(ClearOfTabBars()) }
}

private struct ClearOfTabBars: ViewModifier {
    @Environment(\.tabBarsHeight) private var height
    func body(content: Content) -> some View {
        content.contentMargins(.bottom, height + 24, for: .scrollContent)
    }
}

// MARK: Cards

extension View {
    /// A style C card: the card colour, 8 pt corners and the ink border.
    nonisolated func styleCCard(padding: CGFloat = 12) -> some View {
        self.padding(padding)
            .background(Color.surface, in: .rect(cornerRadius: StyleC.radius))
            .overlay(RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.linestrong, lineWidth: StyleC.border))
    }
}

// MARK: Switch

/// Style C's two-way switch: ink border, the chosen side filled navy (LARD-136, canvas "Larder").
struct StyleCSwitch<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                let selected = option.value == selection
                Button {
                    Feedback.play(.tap)
                    withAnimation(Animation.larder(reduceMotion)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.dm(.subheadline).weight(.bold))
                        .foregroundStyle(selected ? Color.onband : Color.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Color.band : Color.surface)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                if index < options.count - 1 {
                    Rectangle().fill(Color.linestrong).frame(width: StyleC.border)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(.rect(cornerRadius: StyleC.radius))
        .overlay(RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.linestrong, lineWidth: StyleC.border))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

// MARK: Buttons

/// Style C's secondary button: ink-on-tint with the 1.5 pt ink border (replaces `.bordered`).
struct StyleCOutlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dm(.subheadline).weight(.bold))
            .foregroundStyle(isEnabled ? Color.accenttext : Color.muted)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
            .overlay(RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.linestrong, lineWidth: StyleC.border))
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
    }
}

/// Style C's main button: white on the accent red (replaces `.borderedProminent`).
struct StyleCFilledButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.dm(.subheadline).weight(.bold))
            .foregroundStyle(isEnabled ? Color.onaccent : Color.muted)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(isEnabled ? Color.accent : Color.linesoft, in: .rect(cornerRadius: StyleC.radius))
            .contentShape(.rect)
            .modifier(PressEffect(isPressed: configuration.isPressed))
    }
}

extension ButtonStyle where Self == StyleCOutlineButtonStyle {
    static var styleCOutline: StyleCOutlineButtonStyle { StyleCOutlineButtonStyle() }
}

extension ButtonStyle where Self == StyleCFilledButtonStyle {
    static var styleCFilled: StyleCFilledButtonStyle { StyleCFilledButtonStyle() }
}
