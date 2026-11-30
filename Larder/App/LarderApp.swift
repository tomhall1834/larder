import SwiftUI
import SwiftData

@main
struct LarderApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [PantryItem.self])
    }
}

/// Tabs match the designs: Kitchen, Plan, Shop, Today, Train.
struct RootView: View {
    var body: some View {
        TabView {
            Tab("Kitchen", systemImage: "house") { Text("Kitchen") }
            Tab("Plan", systemImage: "calendar") { Text("Week plan") }
            Tab("Shop", systemImage: "cart") { Text("Shopping list") }
            Tab("Today", systemImage: "clock") { Text("Today") }
            Tab("Train", systemImage: "dumbbell") { Text("Fitness plan") }
        }
    }
}
