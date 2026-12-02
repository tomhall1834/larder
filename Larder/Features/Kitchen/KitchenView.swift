import SwiftUI

/// Kitchen home, as in the design: tonight's meal, what to use soon, this week,
/// and the shopping list. Unfolded, it splits into two columns.
struct KitchenView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openTab) private var openTab
    @SceneStorage("kitchen.showingSettings") private var showingSettings = false
    @SceneStorage("kitchen.showingPantry") private var showingPantry = false
    @SceneStorage("kitchen.showingScan") private var showingScan = false
    @SceneStorage("kitchen.showingIdeas") private var showingIdeas = false
    @State private var route: RecipeRoute?

    private var days: [Date] { WeekPlan.days() }
    private var tonight: PlanEntry? {
        store.plan.first { $0.slot == .dinner && Calendar.current.isDateInToday($0.day) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 14) {
                                tonightCard
                                useSoon
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                thisWeek
                                shoppingCard
                            }
                        }
                    } else {
                        tonightCard
                        useSoon
                        thisWeek
                        shoppingCard
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .navigationDestination(isPresented: $showingPantry) { PantryView() }
            .navigationDestination(isPresented: $showingIdeas) { IdeasView() }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .fullScreenCover(isPresented: $showingScan) { ScanView(location: .fridge) }
        }
        // Keep the shopping count in step with the plan and pantry.
        .task(id: store.plan.map(\.id) + store.pantry.map(\.id)) { try? store.updateShoppingFromPlan() }
    }

    // MARK: Header

    private var header: some View {
        ScreenHeader {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Date.now.formatted(.dateTime.weekday(.wide))) · dinner for 2")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
                Text("Larder")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
            }
        } actions: {
            Button { showingScan = true } label: {
                Label("Scan", systemImage: "camera.viewfinder")
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(Color.onaccent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Color.accent, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Scan your fridge, freezer or cupboard")
            Button { showingSettings = true } label: {
                HeaderIcon(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    // MARK: Tonight

    private var tonightCard: some View {
        Button {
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
                Text(tonightDetail)
                    .font(.subheadline)
                    .foregroundStyle(Color.onaccent.opacity(0.85))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color.hero, in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var tonightDetail: String {
        guard let tonight else { return "Nothing planned. Ideas from your pantry, oldest things first" }
        guard let recipe = tonight.recipe else { return "Eating out" }
        if tonight.cookedAt != nil { return "Cooked" }
        let have = Set(recipe.ingredients.compactMap { RecipeMatching.match($0, in: store.pantry)?.id }).count
        let buy = RecipeMatching.missing(recipe.ingredients, in: store.pantry).count
        var parts: [String] = []
        if let minutes = recipe.minutes { parts.append("\(minutes) min") }
        parts.append("uses \(have) thing\(have == 1 ? "" : "s") you have")
        parts.append(buy == 0 ? "nothing to buy" : "\(buy) to buy")
        return parts.joined(separator: " · ")
    }

    // MARK: Use soon

    private var soonItems: [PantryItem] {
        // The next week only: "Use soon" isn't for things that keep for weeks.
        let limit = Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: .now)) ?? .now
        return PantrySorting.sorted(store.pantry.filter { ($0.useBy ?? .distantFuture) <= limit }).prefix(4).map { $0 }
    }

    private var useSoon: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("Use soon", link: store.pantry.isEmpty ? "Pantry" : "All \(store.pantry.count) items") {
                showingPantry = true
            }
            if soonItems.isEmpty {
                emptyCard(store.pantry.isEmpty
                          ? "Nothing in the pantry yet. Scan your fridge to start."
                          : "Nothing with a use-by date coming up.")
            } else {
                // One column at accessibility text sizes, so names aren't cut to a few letters.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                         count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                    ForEach(soonItems) { item in
                        Button { showingPantry = true } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.unit == .count && item.quantity > 1
                                     ? "\(item.name) ×\(item.quantity.formatted(.number.precision(.fractionLength(0...1))))"
                                     : item.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.ink)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                    .multilineTextAlignment(.leading)
                                Text(KitchenText.useSoonLabel(item.useBy))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(colour(UseByStatus(useBy: item.useBy)))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                            .padding(12)
                            .background(Color.surface, in: .rect(cornerRadius: 14))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func colour(_ status: UseByStatus) -> Color {
        switch status {
        case .pastDate, .urgent: .dangertext
        case .soon: .warntext
        case .fine: .accenttext
        }
    }

    // MARK: This week

    private var thisWeek: some View {
        let rows = Array(zip(days, WeekPlan.rows(store.plan, slot: .dinner, days: days)).prefix(4))
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("This week", link: "Edit plan") { openTab("plan") }
            VStack(spacing: 0) {
                ForEach(rows, id: \.0) { day, entry in
                    Button {
                        if let entry, let recipe = entry.recipe {
                            route = RecipeRoute(recipe: recipe, planEntry: entry.id)
                        } else {
                            openTab("plan")
                        }
                    } label: {
                        AdaptiveStack(spacing: 12) {
                            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.muted)
                                .frame(minWidth: 40, alignment: .leading)
                            Text(entry?.title ?? "Nothing planned")
                                .font(.subheadline)
                                .foregroundStyle(entry?.recipe != nil ? Color.ink : Color.muted)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if entry?.cookedAt != nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.accenttext)
                                    .accessibilityLabel("Cooked")
                            }
                        }
                        .frame(minHeight: 44)
                        .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if day != rows.last?.0 { Divider().overlay(Color.linesoft) }
                }
            }
            .padding(.horizontal, 14)
            .background(Color.surface, in: .rect(cornerRadius: 16))
        }
    }

    // MARK: Shopping

    private var shoppingCard: some View {
        let count = store.shopping.filter(\.isActive).count
        return Button { openTab("shop") } label: {
            AdaptiveStack(spacing: 12) {
                Image(systemName: "cart")
                    .font(.title3)
                    .foregroundStyle(count == 0 ? Color.muted : Color.danger)
                    .accessibilityHidden(true)
                Group {
                    if count == 0 {
                        Text("Nothing on the shopping list")
                    } else {
                        Text("**\(count) item\(count == 1 ? "" : "s")** to buy for this week")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("View")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.accenttext)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(minHeight: 52)
            .background(Color.surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line, lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Pieces

    private func sectionHeader(_ title: String, link: String, action: @escaping () -> Void) -> some View {
        AdaptiveStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.ink)
            Spacer(minLength: 8)
            Button(link, action: action)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.accenttext)
                .frame(minHeight: 44)
        }
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.surface, in: .rect(cornerRadius: 14))
    }
}

/// Short use-by wording for the Kitchen cards: "Use by tomorrow", "2 days". Pure, so it's tested.
enum KitchenText {
    static func useSoonLabel(_ useBy: Date?, now: Date = .now, calendar: Calendar = .current) -> String {
        guard let useBy else { return "No date" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: useBy)).day ?? 0
        switch days {
        case ..<0: return "Past its date"
        case 0: return "Use by today"
        case 1: return "Use by tomorrow"
        default: return UseByLabel.text(useBy: useBy, addedAt: now, location: .fridge, now: now, calendar: calendar)
        }
    }
}

#Preview("Kitchen · light") {
    KitchenView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .preferredColorScheme(.light)
}

#Preview("Kitchen · dark") {
    KitchenView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .preferredColorScheme(.dark)
}

#Preview("Kitchen · largest text") {
    KitchenView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .dynamicTypeSize(.accessibility5)
}
