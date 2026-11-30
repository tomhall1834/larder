import SwiftUI

@main
struct LarderApp: App {
    // Household data (pantry for now) lives in Core Data; see docs/decisions.md.
    @State private var household = HouseholdStore()
    // Meal ideas last for the session, across tabs and fold/unfold.
    @State private var ideas = IdeasModel()
    @State private var reminders = ShoppingReminders()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(household)
                .environment(ideas)
                .environment(reminders)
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
            Tab("Today", systemImage: "clock", value: "today") { placeholder("Today") }
            Tab("Train", systemImage: "dumbbell", value: "train") { placeholder("Fitness plan") }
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
        .preferredColorScheme(.light)
}

#Preview("Root · dark") {
    RootView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(ShoppingReminders())
        .preferredColorScheme(.dark)
}

extension EnvironmentValues {
    /// Switches the root tab ("kitchen", "plan", "shop"...), e.g. "Build shopping list" on the Plan tab.
    @Entry var openTab: @MainActor (String) -> Void = { _ in }
}
