import SwiftData
import SwiftUI

@main
struct LarderApp: App {
    // Household data (pantry for now) lives in Core Data; see docs/decisions.md.
    @State private var household: HouseholdStore
    // Meal ideas last for the session, across tabs and fold/unfold.
    @State private var ideas = IdeasModel()
    @State private var reminders = ShoppingReminders()
    // Swaps carry on writing their recipe when the person changes tab (LARD-88).
    @State private var mealSwap = MealSwapModel()
    // Private to this person: goals and food logs (SwiftData), and Apple Health.
    @State private var health: HealthModel
    // Sends today's private glance to the person's own Watch (LA-5).
    @State private var watchLink = WatchLink()
    // The bar above the tab bar (LARD-135).
    @State private var quickActions = QuickActions()
    // Which day Today shows, so the Week tab can open a past day there.
    @State private var todayNavigation = TodayNavigation()
    private let privateStore: ModelContainer

    init() {
        StyleC.applyBarAppearance()
        CloudKitSchemaSetup.runIfAsked()
        privateStore = PrivateStore.makeContainer(inMemory: UITestMode.on)
        PrivateStore.tidy(privateStore)
        PrivateStore.seedUsualsIfAsked(in: privateStore)
        PrivateStore.seedTrainingIfAsked(in: privateStore)
        ClaudeSpendLedger.seedIfAsked()
        // UI tests (`-LarderUITest`, DEBUG) run on sample data in memory, never the real stores.
        let household = UITestMode.on ? HouseholdStore.preview(withPlan: true, withBatches: true) : HouseholdStore()
        let health = HealthModel()
        _household = State(initialValue: household)
        _health = State(initialValue: health)
        // Before launch finishes, so a notification button pressed while the app was closed is handled (LARD-139).
        LarderNotifications.shared.configure(household: household, container: privateStore, health: health)
        LiveActivityCenter.shared.configure(household: household, container: privateStore, health: health)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(WatchGlanceSender())
                .environment(household)
                .environment(ideas)
                .environment(reminders)
                .environment(mealSwap)
                .environment(health)
                .environment(watchLink)
                .environment(quickActions)
                .environment(todayNavigation)
                .modelContainer(privateStore)
                .task { watchLink.start(container: privateStore) }
        }
    }
}

/// `-LarderUITest` (DEBUG only): sample household data and a private store in memory.
enum UITestMode {
    static var on: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-LarderUITest")
        #else
        false
        #endif
    }
}

/// Five tabs in style C (LARD-135): Week, Larder (with the shopping list inside), Today in the
/// centre, Fitness, and Settings. Each tab's quick actions sit above the tab bar.
struct RootView: View {
    static let tabs = ["week", "larder", "today", "fitness", "settings"]

    // SceneStorage keeps the selected tab across fold/unfold and relaunch.
    @SceneStorage("root.tab") private var tab = "today"
    /// Larder or Shopping list, inside the Larder tab.
    @SceneStorage("larder.mode") private var larderMode = LarderMode.larder.rawValue
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalBarEdge) private var verticalBarEdge
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var mealSwap
    @Environment(QuickActions.self) private var quickActions
    @Environment(\.modelContext) private var privateContext
    @Environment(HealthModel.self) private var health
    @Environment(TodayNavigation.self) private var todayNavigation
    @Environment(\.scenePhase) private var scenePhase
    private let notifications = LarderNotifications.shared
    @AppStorage(Welcome.doneKey) private var welcomeDone = false
    @State private var showingWelcome = false
    /// The quick actions and tab bar's height, for each tab's bottom inset.
    @State private var barsHeight: CGFloat = 110
    @State private var safeInsets = EdgeInsets()

    private var actions: [QuickAction] {
        switch tab {
        case "today": [.logFood, .snack, .water]
        case "week": [.planWeek, .batch]
        case "larder": LarderMode(rawValue: larderMode) == .shopping ? [.sendToReminders, .addToList] : [.scan, .addItem, .cook]
        case "fitness": [.startSession, .rebuild]
        default: []
        }
    }

    /// The system tab bar is hidden; ours is drawn over the bottom (folded), and each tab gets the
    /// real size class back so its own two-column layouts still work.
    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Week", systemImage: "calendar", value: "week") { PlanView().modifier(RealWidth(sizeClass, bars: barsHeight)) }
            Tab("Larder", systemImage: "refrigerator", value: "larder") {
                LarderTab(mode: $larderMode).modifier(RealWidth(sizeClass, bars: barsHeight))
            }
            Tab("Today", systemImage: "sun.max", value: "today") { TodayView().modifier(RealWidth(sizeClass, bars: barsHeight)) }
            Tab("Fitness", systemImage: "figure.run", value: "fitness") { FitnessView().modifier(RealWidth(sizeClass, bars: barsHeight)) }
            Tab("Settings", systemImage: "gearshape", value: "settings") {
                SettingsView(isTab: true).modifier(RealWidth(sizeClass, bars: barsHeight))
            }
        }
        .tabViewStyle(.tabBarOnly)
        // The bars sit over the tabs, and each tab keeps its content clear of them with an inset of
        // their measured height: a tab inside a NavigationStack didn't get an outer inset.
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                if !actions.isEmpty {
                    // A short fade, so cards scrolling under the bar end cleanly (Design 09/12).
                    LinearGradient(colors: [Color.bg.opacity(0), Color.bg], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                        .allowsHitTesting(false)
                    // Unfolded, the bar spans the content column, lined up with the cards, and its
                    // background runs to the bottom edge, as there's no tab bar under it.
                    QuickActionBar(actions: actions) { quickActions.send($0) }
                        .frame(maxWidth: showsRail ? .infinity : 640)
                        .frame(maxWidth: .infinity)
                        .background(Color.bg.ignoresSafeArea(edges: showsRail ? [.horizontal, .bottom] : .horizontal))
                }
                // No vertical bar and compact: the bottom tabs. Otherwise the rail takes their place.
                if !showsRail { StyleCTabBar(selection: barSelection) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barsHeight = $0 }
            .ignoresSafeArea(.keyboard)
            // The UI tests check every screen's last row scrolls clear of these (Tommy, 14/12).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tabBars")
        }
        .environment(\.horizontalSizeClass, .compact)
        .tint(.accent)
        .font(.dm(.body))
    }

    /// The tab bar and rail: tapping Today always comes back to today, from a past day too (Tommy, 14/12).
    private var barSelection: Binding<String> {
        Binding(get: { tab }, set: { new in
            if new == "today" { todayNavigation.show(daysBack: 0) }
            tab = new
        })
    }

    var body: some View {
        // Unfolded (regular width): a side rail instead of the bottom bar, in the system's vertical
        // bar column, trailing unless the system says leading (LARD-145, HIG). The TabView keeps its
        // place in the HStack, so the selected tab and each tab's state survive fold and unfold.
        // The tabs keep their safe area, so lists and search bars keep their margins. The rail is
        // drawn from a full-window layer over the system column, and a spacer keeps the tabs clear
        // of any part of it that's wider than the column.
        HStack(spacing: 0) {
            if showsRail, railEdge == .leading { railSpace }
            tabs
            if showsRail, railEdge == .trailing { railSpace }
        }
        .background {
            Color.clear.onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeInsets = $0 }
        }
        .overlay {
            // A full-window row: the rail sits at its edge, as wide as the column (or 84 pt).
            if showsRail {
                HStack(spacing: 0) {
                    if railEdge == .trailing { Spacer(minLength: 0) }
                    StyleCSideRail(selection: barSelection, edge: railEdge, width: railWidth)
                        .padding(.bottom, safeInsets.bottom)
                    if railEdge == .leading { Spacer(minLength: 0) }
                }
                .ignoresSafeArea()
            }
        }
        .environment(\.openTab, { name in
            if let mode = RootView.larderMode(for: name) { larderMode = mode.rawValue }
            tab = RootView.tab(for: name)
        })
        // A tab saved before LARD-90 (Kitchen, Plan, Train) or LARD-135 (Shop) opens its new home.
        .onAppear {
            if let mode = RootView.larderMode(for: tab) { larderMode = mode.rawValue }
            tab = RootView.tab(for: tab)
        }
        // Keeps the shopping list in step with the plan and pantry, as the Kitchen tab used to.
        .task(id: store.plan.map(\.id) + store.pantry.map(\.id)) { _ = try? store.updateShoppingFromPlan() }
        .task { TrainingRecords.ensurePlan(context: privateContext) }
        // A Claude key saved before it synced moves to iCloud Keychain, so a new phone gets it (Tommy, 15/12).
        .task { try? ClaudeAPIKey().moveToSyncIfNeeded() }
        .task { checkWelcome() }
        // Notifications (LARD-139): planned again whenever the app comes and goes; Health writes
        // that failed while locked are made on open; a tapped notification opens its tab.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: Task { await notifications.reschedule(includeWater: true) }
            case .active:
                Task {
                    await HealthSync.flush(context: privateContext, health: health)
                    await notifications.reschedule()
                }
            default: break
            }
        }
        .onChange(of: notifications.destination) { _, _ in openDestination() }
        // Live Activities open these (LARD-146 to LARD-150).
        .onOpenURL { notifications.open($0) }
        // The iPhone widgets' snapshot (Tommy, 10/12).
        .modifier(TodayWidgetUpdater())
        .onChange(of: store.shopping) { LiveActivityCenter.shared.syncShopping() }
        .onAppear { openDestination() }
        .fullScreenCover(isPresented: $showingWelcome) {
            WelcomeView {
                welcomeDone = true
                showingWelcome = false
                tab = "today"
            }
        }
        .alert("Couldn't write the recipe", isPresented: Binding(get: { mealSwap.failure != nil },
                                                                  set: { if !$0 { mealSwap.failure = nil } })) {
            Button("OK") { mealSwap.failure = nil }
        } message: {
            Text(mealSwap.failure ?? "")
        }
    }

    /// The rail goes in the system's vertical bar wherever there is one (the Duo open and closed,
    /// HIG), and in regular width; the bottom bar only on a compact screen without one (Tommy, 15/12).
    private var showsRail: Bool { sizeClass == .regular || verticalBarEdge != .none }
    private var railEdge: HorizontalEdge { verticalBarEdge.railEdge }
    /// The system column on the rail's edge, from the safe area.
    private var railColumn: CGFloat { railEdge == .leading ? safeInsets.leading : safeInsets.trailing }
    /// As wide as the column, or 84 pt if that's wider.
    private var railWidth: CGFloat { max(84, railColumn) }
    /// The part of the rail inside the safe area.
    private var railSpace: some View { Color.clear.frame(width: max(0, railWidth - railColumn)) }

    private func openDestination() {
        guard let destination = notifications.takeDestination() else { return }
        if let mode = RootView.larderMode(for: destination.tab) { larderMode = mode.rawValue }
        tab = RootView.tab(for: destination.tab)
        if let action = destination.action { quickActions.send(action) }
    }

    /// First run (LARD-127). A phone with a larder or a goal already is set up, so it's marked done quietly.
    private func checkWelcome() {
        let hasGoal = ((try? privateContext.fetchCount(FetchDescriptor<GoalRecord>())) ?? 0) > 0
        if Welcome.shouldShow(done: welcomeDone, hasPantry: !store.pantry.isEmpty, hasGoal: hasGoal, forced: Welcome.forced) {
            showingWelcome = true
        } else if !welcomeDone {
            welcomeDone = true
        }
    }

    /// Opening "shop" (the old tab, or "Build shopping list" on Week) shows Larder's shopping list;
    /// opening "larder" shows the larder itself (LARD-136).
    static func larderMode(for name: String) -> LarderMode? {
        switch name {
        case "shop": .shopping
        case "recipes", "book": .recipes
        case "larder", "pantry": .larder
        default: nil
        }
    }

    /// The tab for a name, old names included.
    static func tab(for name: String) -> String {
        switch name {
        case "plan": "week"
        case "train": "fitness"
        case "kitchen": "today"
        case "pantry", "shop", "recipes", "book": "larder"
        default: tabs.contains(name) ? name : "today"
        }
    }

}

#Preview("Root · light") {
    RootView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(ShoppingReminders())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(QuickActions())
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Root · dark") {
    RootView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(ShoppingReminders())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(QuickActions())
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

/// Gives a tab back the window's real width class (see RootView).
private struct RealWidth: ViewModifier {
    let sizeClass: UserInterfaceSizeClass?
    let bars: CGFloat
    init(_ sizeClass: UserInterfaceSizeClass?, bars: CGFloat) {
        self.sizeClass = sizeClass
        self.bars = bars
    }
    func body(content: Content) -> some View {
        content
            .environment(\.horizontalSizeClass, sizeClass)
            .environment(\.tabBarsHeight, bars)
            // Style C draws its own tab bar (LARD-135), over the tab; this keeps content above it.
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: bars).allowsHitTesting(false) }
            .toolbarVisibility(.hidden, for: .tabBar)
    }
}

extension EnvironmentValues {
    /// Switches the root tab ("week", "larder", "today", "fitness", "settings"; "shop" and "recipes"
    /// open the Larder tab's shopping list and recipe book), e.g. "Build shopping list" on the Week tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}

/// The Larder tab (LARD-135): the larder, or the shopping list, under one switch.
enum LarderMode: String {
    case larder, shopping, recipes
}

struct LarderTab: View {
    @Binding var mode: String
    @Environment(HouseholdStore.self) private var store

    private var current: LarderMode { LarderMode(rawValue: mode) ?? .larder }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge)
    }
    private var toBuy: Int { store.shopping.filter(\.isActive).count }
    private var food: Int { store.pantry.filter { !$0.isStaple }.count }

    var body: some View {
        VStack(spacing: 0) {
            StyleCSwitch(options: [(LarderMode.larder, "Larder"),
                                   (LarderMode.shopping, toBuy > 0 ? "Shopping · \(toBuy)" : "Shopping"),
                                   (LarderMode.recipes, "Recipes")],
                         selection: Binding(get: { current }, set: { mode = $0.rawValue }))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.bg)
            // The list slides the way the switch moves: Larder from the left, Recipes from the right.
            ZStack {
                switch current {
                case .larder: NavigationStack { PantryView() }.transition(slide(from: .leading))
                case .shopping: ShoppingView().transition(slide(from: .trailing))
                case .recipes: NavigationStack { RecipeBookView(embedded: true) }.transition(slide(from: .trailing))
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
        }
        .background(Color.bg)
        .titleBand("Larder", subtitle: subtitle)
    }

    private var subtitle: String {
        switch current {
        case .larder: "\(food) thing\(food == 1 ? "" : "s") in"
        case .shopping: "Shopping list · \(toBuy) to buy"
        case .recipes: "Recipe book · \(store.recipeBook.count) recipes"
        }
    }
}
