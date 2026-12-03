import SwiftData
import SwiftUI

@main
struct LarderApp: App {
    // Household data (pantry for now) lives in Core Data; see docs/decisions.md.
    @State private var household = HouseholdStore()
    // Meal ideas last for the session, across tabs and fold/unfold.
    @State private var ideas = IdeasModel()
    @State private var reminders = ShoppingReminders()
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
                .environment(health)
                .environment(watchLink)
                .modelContainer(privateStore)
                .task { watchLink.start(container: privateStore) }
        }
    }
}

/// Tabs match the designs: Kitchen, Plan, Shop, Today, Train.
struct RootView: View {
    // SceneStorage keeps the selected tab across fold/unfold and relaunch.
    @SceneStorage("root.tab") private var tab = "kitchen"
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        // In regular width (the Duo unfolded) iOS moves the tab bar to the top. The tabs stay at the
        // bottom, within thumb reach (LARD-81): the TabView sees compact width, and each tab gets the
        // real size class back so its own two-column layouts still work.
        TabView(selection: $tab) {
            Tab("Kitchen", systemImage: "house", value: "kitchen") { KitchenView().modifier(RealWidth(sizeClass)) }
            Tab("Plan", systemImage: "calendar", value: "plan") { PlanView().modifier(RealWidth(sizeClass)) }
            Tab("Shop", systemImage: "cart", value: "shop") { ShoppingView().modifier(RealWidth(sizeClass)) }
            Tab("Today", systemImage: "clock", value: "today") { TodayView().modifier(RealWidth(sizeClass)) }
            Tab("Train", systemImage: "dumbbell", value: "train") { FitnessView().modifier(RealWidth(sizeClass)) }
        }
        .environment(\.horizontalSizeClass, .compact)
        .tint(.accent)
        .sensoryFeedback(.selection, trigger: tab)
        .environment(\.openTab, { tab = $0 })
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
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Root · dark") {
    RootView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(ShoppingReminders())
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
    /// Switches the root tab ("kitchen", "plan", "shop"...), e.g. "Build shopping list" on the Plan tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}
