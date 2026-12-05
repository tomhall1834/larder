import SwiftData
import SwiftUI

@main
struct LarderApp: App {
    // Household data (pantry for now) lives in Core Data; see docs/decisions.md.
    @State private var household = HouseholdStore()
    // Meal ideas last for the session, across tabs and fold/unfold.
    @State private var ideas = IdeasModel()
    @State private var reminders = ShoppingReminders()
    // Swaps carry on writing their recipe when the person changes tab (LARD-88).
    @State private var mealSwap = MealSwapModel()
    // Private to this person: goals and food logs (SwiftData), and Apple Health.
    @State private var health = HealthModel()
    // Sends today's private glance to the person's own Watch (LA-5).
    @State private var watchLink = WatchLink()
    private let privateStore: ModelContainer

    init() {
        privateStore = PrivateStore.makeContainer()
        PrivateStore.tidy(privateStore)
        PrivateStore.seedUsualsIfAsked(in: privateStore)
        PrivateStore.seedTrainingIfAsked(in: privateStore)
        ClaudeSpendLedger.seedIfAsked()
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
                .modelContainer(privateStore)
                .task { watchLink.start(container: privateStore) }
        }
    }
}

/// Four tabs (LARD-90): Today (home: tracking, health, today's meals and session), Week (meals and
/// exercise for each day), Larder (what's in) and Shop.
struct RootView: View {
    static let tabs = ["today", "week", "larder", "shop"]

    // SceneStorage keeps the selected tab across fold/unfold and relaunch.
    @SceneStorage("root.tab") private var tab = "today"
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var mealSwap
    @Environment(\.modelContext) private var privateContext

    var body: some View {
        // In regular width (the Duo unfolded) iOS moves the tab bar to the top. The tabs stay at the
        // bottom, within thumb reach (LARD-81): the TabView sees compact width, and each tab gets the
        // real size class back so its own two-column layouts still work.
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.max", value: "today") { TodayView().modifier(RealWidth(sizeClass)) }
            Tab("Week", systemImage: "calendar", value: "week") { PlanView().modifier(RealWidth(sizeClass)) }
            Tab("Larder", systemImage: "refrigerator", value: "larder") {
                NavigationStack { PantryView() }.modifier(RealWidth(sizeClass))
            }
            Tab("Shop", systemImage: "cart", value: "shop") { ShoppingView().modifier(RealWidth(sizeClass)) }
        }
        .environment(\.horizontalSizeClass, .compact)
        .tint(.accent)
        .sensoryFeedback(.selection, trigger: tab)
        .environment(\.openTab, { tab = RootView.tab(for: $0) })
        // A tab saved before LARD-90 (Kitchen, Plan, Train) opens its new home.
        .onAppear { tab = RootView.tab(for: tab) }
        // Keeps the shopping list in step with the plan and pantry, as the Kitchen tab used to.
        .task(id: store.plan.map(\.id) + store.pantry.map(\.id)) { _ = try? store.updateShoppingFromPlan() }
        .task { TrainingRecords.ensurePlan(context: privateContext) }
        .alert("Couldn't write the recipe", isPresented: Binding(get: { mealSwap.failure != nil },
                                                                  set: { if !$0 { mealSwap.failure = nil } })) {
            Button("OK") { mealSwap.failure = nil }
        } message: {
            Text(mealSwap.failure ?? "")
        }
    }

    /// The tab for a name, old names included.
    static func tab(for name: String) -> String {
        switch name {
        case "plan", "train": "week"
        case "kitchen": "today"
        case "pantry": "larder"
        default: tabs.contains(name) ? name : "today"
        }
    }

    private func placeholder(_ title: String) -> some View {
        Text(title)
            .font(.larderSection)
            .foregroundStyle(.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.bg)
    }
}

#Preview("Root · light") {
    RootView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(ShoppingReminders())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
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
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

/// Gives a tab back the window's real width class (see RootView).
private struct RealWidth: ViewModifier {
    let sizeClass: UserInterfaceSizeClass?
    init(_ sizeClass: UserInterfaceSizeClass?) { self.sizeClass = sizeClass }
    func body(content: Content) -> some View { content.environment(\.horizontalSizeClass, sizeClass) }
}

extension EnvironmentValues {
    /// Switches the root tab ("today", "week", "larder", "shop"), e.g. "Build shopping list" on the Week tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}
