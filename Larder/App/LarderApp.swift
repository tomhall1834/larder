import SwiftUI

@main
struct LarderApp: App {
    // Household data (pantry for now) lives in Core Data; see docs/decisions.md.
    @State private var household = HouseholdStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(household)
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
            Tab("Plan", systemImage: "calendar", value: "plan") { placeholder("Week plan") }
            Tab("Shop", systemImage: "cart", value: "shop") { placeholder("Shopping list") }
            Tab("Today", systemImage: "clock", value: "today") { placeholder("Today") }
            Tab("Train", systemImage: "dumbbell", value: "train") { placeholder("Fitness plan") }
        }
        .tint(.accent)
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
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Root · dark") {
    RootView()
        .environment(HouseholdStore.preview())
        .preferredColorScheme(.dark)
}
