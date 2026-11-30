import SwiftUI

/// Kitchen home. For now: header, Settings, tonight's meal, and the way into Pantry and Scan.
/// The full "Use soon" and "This week" home arrives later in Milestone 1.
struct KitchenView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @SceneStorage("kitchen.showingSettings") private var showingSettings = false
    @SceneStorage("kitchen.showingPantry") private var showingPantry = false
    @SceneStorage("kitchen.showingScan") private var showingScan = false
    @SceneStorage("kitchen.showingIdeas") private var showingIdeas = false
    @State private var route: RecipeRoute?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    tonightCard
                    if sizeClass == .regular {
                        // Unfolded iPhone Duo: two columns.
                        HStack(alignment: .top, spacing: 14) {
                            pantryCard
                            scanCard
                        }
                    } else {
                        pantryCard
                        scanCard
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .navigationDestination(isPresented: $showingPantry) {
                PantryView()
            }
            .navigationDestination(isPresented: $showingIdeas) {
                IdeasView()
            }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .fullScreenCover(isPresented: $showingScan) {
                ScanView(location: .fridge)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Date.now, format: .dateTime.weekday(.wide))
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                Text("Larder")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
            }
            Spacer()
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .foregroundStyle(.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: .circle)
            }
            .accessibilityLabel("Settings")
        }
    }

    private var pantryCard: some View {
        let soon = store.pantry.filter {
            let status = UseByStatus(useBy: $0.useBy)
            return status == .urgent || status == .pastDate || status == .soon
        }.count
        return Button { showingPantry = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("Pantry", systemImage: "refrigerator")
                    .font(.headline)
                    .foregroundStyle(.ink)
                Text(store.pantry.isEmpty ? "Nothing in yet" : "\(store.pantry.count) items")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                if soon > 0 {
                    Text("\(soon) to use soon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.warntext)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.warntint, in: .rect(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .padding(16)
            .background(Color.surface, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var scanCard: some View {
        Button { showingScan = true } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label("Scan fridge", systemImage: "camera.viewfinder")
                    .font(.headline)
                    .foregroundStyle(Color.onaccent)
                Text("Photo, then check the list")
                    .font(.subheadline)
                    .foregroundStyle(Color.onaccent.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
            .padding(16)
            .background(Color.accent, in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The design's dark "Tonight" card: tonight's planned dinner, or a way into ideas.
    private var tonightCard: some View {
        let tonight = store.plan.first { $0.slot == .dinner && Calendar.current.isDateInToday($0.day) }
        return Button {
            if let tonight, let recipe = tonight.recipe {
                route = RecipeRoute(recipe: recipe, planEntry: tonight.id)
            } else {
                showingIdeas = true
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("TONIGHT")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.onaccent.opacity(0.7))
                Text(tonight?.title ?? "What can I cook?")
                    .font(.system(.title2, design: .rounded, weight: .heavy))
                    .foregroundStyle(Color.onaccent)
                    .multilineTextAlignment(.leading)
                Text(tonightDetail(tonight))
                    .font(.subheadline)
                    .foregroundStyle(Color.onaccent.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color.hero, in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tonightDetail(_ tonight: PlanEntry?) -> String {
        guard let tonight else { return "Ideas from your pantry, using up the oldest things first" }
        guard let recipe = tonight.recipe else { return "Eating out" }
        if tonight.cookedAt != nil { return "Cooked" }
        let ingredients = recipe.ingredients
        let have = Set(ingredients.compactMap { RecipeMatching.match($0, in: store.pantry)?.id }).count
        let buy = RecipeMatching.missing(ingredients, in: store.pantry).count
        var parts: [String] = []
        if let minutes = recipe.minutes { parts.append("\(minutes) min") }
        parts.append("uses \(have) thing\(have == 1 ? "" : "s") you have")
        parts.append(buy == 0 ? "nothing to buy" : "\(buy) to buy")
        return parts.joined(separator: " · ")
    }
}

#Preview("Kitchen · light") {
    KitchenView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.light)
}

#Preview("Kitchen · dark") {
    KitchenView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .preferredColorScheme(.dark)
}
