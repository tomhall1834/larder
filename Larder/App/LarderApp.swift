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

/// Five tabs (LARD-90, LARD-92): Today (home: tracking, health, today's meals and session), Week (meals
/// and exercise for each day), Larder (what's in), Shop, and Fitness (the training plan and its settings).
struct RootView: View {
    static let tabs = ["today", "week", "larder", "shop", "fitness"]

    // SceneStorage keeps the selected tab across fold/unfold and relaunch.
    @SceneStorage("root.tab") private var tab = "today"
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var mealSwap
    @Environment(\.modelContext) private var privateContext
    @AppStorage(Welcome.doneKey) private var welcomeDone = false
    @State private var showingWelcome = false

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
            Tab("Fitness", systemImage: "figure.run", value: "fitness") { FitnessView().modifier(RealWidth(sizeClass)) }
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
        .task { checkWelcome() }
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

    /// First run (LARD-127). A phone with a larder or a goal already is set up, so it's marked done quietly.
    private func checkWelcome() {
        let hasGoal = ((try? privateContext.fetchCount(FetchDescriptor<GoalRecord>())) ?? 0) > 0
        if Welcome.shouldShow(done: welcomeDone, hasPantry: !store.pantry.isEmpty, hasGoal: hasGoal, forced: Welcome.forced) {
            showingWelcome = true
        } else if !welcomeDone {
            welcomeDone = true
        }
    }

    /// The tab for a name, old names included.
    static func tab(for name: String) -> String {
        switch name {
        case "plan": "week"
        case "train": "fitness"
        case "kitchen": "today"
        case "pantry": "larder"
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
    /// Switches the root tab ("today", "week", "larder", "shop", "fitness"), e.g. "Build shopping list" on the Week tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}
