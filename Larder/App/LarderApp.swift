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

    var body: some View {
        TabView(selection: $tab) {
            Tab("Kitchen", systemImage: "house", value: "kitchen") { KitchenView() }
            Tab("Plan", systemImage: "calendar", value: "plan") { PlanView() }
            Tab("Shop", systemImage: "cart", value: "shop") { ShoppingView() }
            Tab("Today", systemImage: "clock", value: "today") { TodayView() }
            Tab("Train", systemImage: "dumbbell", value: "train") { FitnessView() }
        }
        .tint(.accent)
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

extension EnvironmentValues {
    /// Switches the root tab ("kitchen", "plan", "shop"...), e.g. "Build shopping list" on the Plan tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}
