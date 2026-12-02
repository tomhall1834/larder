import SwiftUI

/// The week plan: today and the next six days, dinners or lunches for 2.
/// Drag rows to move meals between days. Unfolded, meal ideas sit alongside.
struct PlanView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openTab) private var openTab
    @Environment(ShoppingReminders.self) private var reminders
    @SceneStorage("plan.slot") private var slotRaw = MealSlot.dinner.rawValue
    @SceneStorage("plan.earlier") private var showingEarlier = false

    @State private var route: RecipeRoute?
    @State private var ideasTarget: PlanTarget?
    @State private var showingIdeas = false
    @State private var choosingFor: Date?
    @State private var saveError: String?
    /// "Plan my week" (LARD-74). Kept here so the draft survives folding and unfolding.
    @State private var weekDraft = WeekDraftModel()
    @State private var planningWeek = false
    @State private var acceptedCount: Int?

    private var slot: MealSlot { MealSlot(rawValue: slotRaw) ?? .dinner }

    var body: some View {
        NavigationStack {
            Group {
                if sizeClass == .regular {
                    HStack(spacing: 0) {
                        week
                        Divider().overlay(Color.line)
                        IdeasView(embedded: true)
                    }
                } else {
                    week
                }
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .navigationDestination(item: $ideasTarget) { IdeasView(target: $0) }
            .navigationDestination(isPresented: $showingIdeas) { IdeasView() }
        }
        #if DEBUG
        .task {
            // `-LarderPastMealFixture`: yesterday's dinner, so "Earlier" can be checked in the simulator.
            guard ProcessInfo.processInfo.arguments.contains("-LarderPastMealFixture"),
                  BackdatedCooking.earlier(store.plan, slot: .dinner).isEmpty,
                  let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))
            else { return }
            try? store.addToPlan(Recipe.samples[0], on: yesterday)
        }
        #endif
        .sheet(isPresented: $planningWeek) {
            PlanWeekView(slot: slot, model: weekDraft) { count in acceptedCount = count }
        }
        .alert("Your week is planned", isPresented: Binding(get: { acceptedCount != nil }, set: { if !$0 { acceptedCount = nil } })) {
            if (acceptedCount ?? 0) > 0 {
                Button("Send to Reminders") {
                    Task { await reminders.sync(store) }
                    openTab("shop")
                }
                Button("Open shopping list") { openTab("shop") }
            }
            Button("OK", role: .cancel) {}
        } message: {
            let count = acceptedCount ?? 0
            Text(count == 0 ? "You have everything for it." : "\(count) thing\(count == 1 ? " is" : "s are") on the shopping list for it.")
        }
        .alert("Couldn't change the plan", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private var week: some View {
        let days = WeekPlan.days()
        let rows = WeekPlan.rows(store.plan, slot: slot, days: days)
        return List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This week")
                            .font(.larderTitle)
                            .foregroundStyle(.ink)
                        Text("\(slot.title) for 2 · \(WeekPlan.rangeText(days))")
                            .font(.subheadline)
                            .foregroundStyle(.muted)
                    }
                    Button { planningWeek = true } label: {
                        Label("Plan my week", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.onaccent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.hero, in: .rect(cornerRadius: 12))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Drafts the week's \(slot.title.lowercased()) for you to check before they go in the plan")
                    Picker("Meal", selection: $slotRaw) {
                        ForEach(MealSlot.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 10, trailing: 20))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section {
                ForEach(Array(zip(days, rows)), id: \.0) { day, entry in
                    row(day: day, entry: entry, rows: rows, days: days)
                }
                .onMove { source, destination in
                    move(rows: rows, days: days, source: source, destination: destination)
                }
                Text("Drag a meal to another day, or touch and hold it for more.")
                    .font(.footnote)
                    .foregroundStyle(.muted)
                    .listRowInsets(EdgeInsets(top: 6, leading: 24, bottom: 0, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
            }

            earlierSection

            if sizeClass != .regular {
                Section {
                    Button { showingIdeas = true } label: {
                        Text(rows.contains(where: { $0 == nil }) ? "Fill the empty days from my pantry" : "More ideas from my pantry")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.accentline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { shoppingButton }
        .confirmationDialog(choosingFor.map { "\($0.formatted(.dateTime.weekday(.wide))) \(slot.singular)" } ?? "",
                            isPresented: Binding(get: { choosingFor != nil }, set: { if !$0 { choosingFor = nil } }),
                            titleVisibility: .visible, presenting: choosingFor) { day in
            Button("Ideas from my pantry") { ideasTarget = PlanTarget(day: day, slot: slot) }
            Button("Eating out or takeaway") { change { try store.skip(day: day, slot: slot) } }
        }
    }

    /// The last 14 days, so a meal can be marked cooked afterwards (LARD-70).
    @ViewBuilder
    private var earlierSection: some View {
        let earlier = BackdatedCooking.earlier(store.plan, slot: slot)
        if !earlier.isEmpty {
            let notMarked = earlier.filter { $0.cookedAt == nil }.count
            Section {
                DisclosureGroup(isExpanded: $showingEarlier) {
                    ForEach(earlier) { entry in
                        Button {
                            if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id) }
                        } label: {
                            earlierRow(entry)
                        }
                        .buttonStyle(.plain)
                        .moveDisabled(true)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Earlier")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.ink)
                        Text(notMarked == 0 ? "Last 2 weeks · all marked cooked"
                                            : "Last 2 weeks · \(notMarked) not marked cooked")
                            .font(.caption)
                            .foregroundStyle(notMarked == 0 ? Color.muted : Color.warntext)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .tint(.ink)
                .moveDisabled(true)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))
            .listRowBackground(Color.clear)
        }
    }

    private func earlierRow(_ entry: PlanEntry) -> some View {
        AdaptiveStack(spacing: 10) {
            Text(entry.day.formatted(.dateTime.weekday(.abbreviated).day()))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.muted)
                .frame(minWidth: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline)
                    .foregroundStyle(.ink)
                Text(entry.cookedAt == nil ? "Tap to mark cooked" : "Cooked")
                    .font(.caption)
                    .foregroundStyle(entry.cookedAt == nil ? Color.muted : Color.accenttext)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let rating = entry.recipe?.rating {
                Image(systemName: rating == .up ? "hand.thumbsup.fill" : "hand.thumbsdown.fill")
                    .foregroundStyle(rating == .up ? Color.accenttext : Color.dangertext)
                    .accessibilityHidden(true)
            }
            if entry.cookedAt != nil {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.accenttext)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.day.formatted(.dateTime.weekday(.wide).day())): \(entry.title). \(entry.cookedAt == nil ? "Not marked cooked" : "Cooked")\(entry.recipe?.rating == .up ? ", liked" : entry.recipe?.rating == .down ? ", not liked" : "")")
    }

    /// "Build shopping list · 7 items": updates the list from the plan and opens the Shop tab.
    private var shoppingButton: some View {
        let count = ShoppingPlanner.plan(store.plan, pantry: store.pantry, days: WeekPlan.days()).needs.count
        return Button {
            change { try store.updateShoppingFromPlan() }
            openTab("shop")
        } label: {
            Text(count == 0 ? "Shopping list · nothing to buy" : "Build shopping list · \(count) item\(count == 1 ? "" : "s")")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accent, in: .rect(cornerRadius: 14))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
        // A bar pinned over the list: capped so it can't cover the plan at the largest sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private func row(day: Date, entry: PlanEntry?, rows: [PlanEntry?], days: [Date]) -> some View {
        Button {
            if let entry, let recipe = entry.recipe {
                route = RecipeRoute(recipe: recipe, planEntry: entry.id)
            } else {
                choosingFor = day
            }
        } label: {
            PlanRow(day: day, entry: entry, pantry: store.pantry)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background { rowBackground(entry) }
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 3, leading: 20, bottom: 3, trailing: 20))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .moveDisabled(entry == nil)
        .contextMenu {
            if let entry {
                Menu("Move to", systemImage: "arrow.up.arrow.down") {
                    ForEach(days.filter { !Calendar.current.isDate($0, inSameDayAs: day) }, id: \.self) { other in
                        Button(other.formatted(.dateTime.weekday(.wide).day())) {
                            let moves = WeekPlan.moveTo(entry, day: other, rows: rows, days: days)
                            change { try store.moveEntries(moves) }
                        }
                    }
                }
                if entry.recipe != nil {
                    Button("Eating out instead", systemImage: "fork.knife") {
                        change { try store.skip(day: day, slot: slot) }
                    }
                }
                Button("Remove", systemImage: "trash", role: .destructive) {
                    change { try store.removePlanEntry(entry.id) }
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if let entry {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    change { try store.removePlanEntry(entry.id) }
                }
                .tint(.danger)
                if entry.recipe != nil {
                    Button("Eating out", systemImage: "fork.knife") {
                        change { try store.skip(day: day, slot: slot) }
                    }
                    .tint(.muted)
                }
            }
        }
    }

    @ViewBuilder
    private func rowBackground(_ entry: PlanEntry?) -> some View {
        if entry?.recipe != nil {
            RoundedRectangle(cornerRadius: 12).fill(Color.surface)
        } else {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.linestrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
    }

    private func move(rows: [PlanEntry?], days: [Date], source: IndexSet, destination: Int) {
        let moves = WeekPlan.move(rows, days: days, fromOffsets: source, toOffset: destination)
        guard !moves.isEmpty else { return }
        change { try store.moveEntries(moves) }
    }

    private func change(_ action: () throws -> Void) {
        do { try action() } catch { saveError = "Your plan wasn't changed. Please try again." }
    }
}

private struct PlanRow: View {
    let day: Date
    let entry: PlanEntry?
    let pantry: [PantryItem]

    var body: some View {
        AdaptiveStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                Text(day.formatted(.dateTime.day()))
                    .font(.caption)
                    .foregroundStyle(.muted)
            }
            .frame(minWidth: 40, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry?.title ?? "Empty")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(entry?.recipe != nil ? Color.ink : Color.muted)
                Text(note)
                    .font(.caption)
                    .foregroundStyle(noteColour)
                if let defrost {
                    Label(defrost, systemImage: "snowflake")
                        .labelStyle(DefrostLabelStyle())
                        .font(.caption)
                        .foregroundStyle(.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if entry != nil {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.muted)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide).day())): \(entry?.title ?? "nothing planned"). \(note)\(defrost.map { ". \($0)" } ?? "")")
    }

    /// "Salmon fillets from the freezer: defrost Tuesday night", until it's cooked.
    private var defrost: String? {
        guard let entry, let recipe = entry.recipe, entry.cookedAt == nil else { return nil }
        return RecipeMatching.defrostLine(recipe.ingredients, in: pantry, cookingOn: day)
    }

    private var note: String {
        guard let entry else { return "Tap to add" }
        guard let recipe = entry.recipe else { return "Skipped" }
        if entry.cookedAt != nil { return "Cooked" }
        return RecipeMatching.needLine(recipe.ingredients, in: pantry)
    }

    private var noteColour: Color {
        guard let entry, entry.recipe != nil else { return .muted }
        if entry.cookedAt != nil { return .accenttext }
        return note == "Nothing to buy" ? .muted : .dangertext
    }
}

/// A small snowflake before the text, aligned to its first line.
private struct DefrostLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.imageScale(.small).accessibilityHidden(true)
            configuration.title
        }
    }
}

#Preview("Plan · light") {
    PlanView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .preferredColorScheme(.light)
}

#Preview("Plan · dark") {
    PlanView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .preferredColorScheme(.dark)
}
