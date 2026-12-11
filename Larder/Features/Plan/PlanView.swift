import SwiftData
import SwiftUI

/// The Week tab (LARD-80, LARD-90): a card per day, today first, each with breakfast, lunch, dinner
/// and the day's exercise. Swap any meal in one tap, drag a meal or use Move to. Unfolded, meal ideas
/// sit alongside.
struct PlanView: View {
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var swap
    @Environment(\.modelContext) private var privateContext
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openTab) private var openTab
    @Environment(ShoppingReminders.self) private var reminders
    @SceneStorage("plan.earlier") private var showingEarlier = false

    @State private var route: RecipeRoute?
    /// The meal just swapped in, opened once the swap sheet has gone (Tommy, 09/12).
    @State private var swapped: RecipeRoute?

    private func openSwapped() {
        guard let swapped else { return }
        self.swapped = nil
        route = swapped
    }
    /// The meal being swapped or planned (LARD-88).
    @State private var swapping: PlanTarget?
    @State private var exerciseDate: Date?
    /// Ideas, Progress or the recipe book, pushed on the Week tab. One value-based destination:
    /// the on/off ones (kept in scene storage) could leave SwiftUI updating the link forever (LARD-102).
    @State private var screen: WeekScreen?
    /// The meal being moved with "Move to…" (LARD-80).
    @State private var moving: PlanEntry?
    @State private var pendingMove: PendingMove?
    /// Lets a moved meal slide from its old row to its new one (LARD-81).
    @Namespace private var planRows
    @State private var saveError: String?
    /// "Plan my week" (Tommy, 11/12). Kept here so the answers survive folding and unfolding.
    @State private var planFlow = PlanFlowModel()
    @State private var planningWeek = false
    @State private var planningBatch = false
    @State private var acceptedCount: Int?
    /// "Clear the week" (LARD-99): asking first, then what was cleared, for Undo.
    @State private var confirmingClear = false
    @State private var cleared: [PlanEntry] = []
    @AppStorage(PlanFromStock.key) private var planFromStock = false
    /// The food log, so meals logged with Log food show as eaten (Tommy, 11/12). Private to this person.
    @Query private var loggedFood: [FoodLogEntry]

    init() {
        let since = Calendar.current.date(byAdding: .day, value: -14, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
        _loggedFood = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= since })
    }

    private var loggedMeals: [Date: [MealSlot: LoggedMeal]] {
        LoggedMeals.byDay(loggedFood.map { .init(at: $0.loggedAt, meal: $0.meal, name: $0.name, kcal: $0.kcal) })
    }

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
            .titleBand("Week", subtitle: "For 2 · \(WeekPlan.rangeText(WeekPlan.days()))")
            .toolbar(.hidden, for: .navigationBar)
            .onQuickAction([.planWeek, .batch]) { action in
                if action == .planWeek { planningWeek = true } else { planningBatch = true }
            }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .navigationDestination(item: $exerciseDate) { TrainingDayScreen(date: $0) }
            .navigationDestination(item: $screen) { screen in
                switch screen {
                case .ideas: IdeasView()
                case .progress: ProgressScreen()
                case .book: RecipeBookView()
                }
            }
        }
        #if DEBUG
        .task {
            // `-LarderBatchFixture`: sample batches, so Prep & bake can be checked in the simulator.
            if ProcessInfo.processInfo.arguments.contains("-LarderBatchFixture"), store.batches.isEmpty {
                store.addSampleBatches()
            }
        }
        .task {
            // `-LarderPastMealFixture`: yesterday's dinner, so "Earlier" can be checked in the simulator.
            guard ProcessInfo.processInfo.arguments.contains("-LarderPastMealFixture"),
                  BackdatedCooking.earlier(store.plan, slot: .dinner).isEmpty,
                  let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now))
            else { return }
            try? store.addToPlan(Recipe.samples[0], on: yesterday)
        }
        #endif
        .task(id: planFromStock) {
            // "Plan meals" on the Larder tab (LARD-95).
            guard planFromStock else { return }
            planFromStock = false
            planningWeek = true
        }
        .sheet(isPresented: $planningWeek) {
            PlanFlowView(model: planFlow) { count in acceptedCount = count }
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
        let plan = store.plan
        let logged = loggedMeals
        let missed = PlanMoves.missed(plan, logged: logged)
        return WithTraining(dates: days) { training in ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header(days)
                // Batches to make, and made ones ready for meals (prep and bake, Tommy 07/12); at the
                // top since Tommy, 09/12.
                PrepBakeCard()
                // Days within and above target (Tommy, 09/12); a day opens on Today.
                TargetDaysCard()
                if let first = missed.first {
                    NotCookedBanner(entry: first, more: missed.count - 1,
                                    canMoveToToday: moveToTodayMoves(first) != nil,
                                    moveToToday: { if let moves = moveToTodayMoves(first) { request(moves) } },
                                    pickDay: { moving = first },
                                    skip: { change { try store.skipMissed(first) } },
                                    cooked: { if let recipe = first.recipe { route = RecipeRoute(recipe: recipe, planEntry: first.id) } })
                }
                ForEach(days, id: \.self) { day in
                    PlanDayCard(day: day, isToday: Calendar.current.isDateInToday(day),
                                entries: MealSlot.allCases.map { PlanMoves.entry(plan, day: day, slot: $0) },
                                pantry: store.pantry,
                                writing: swap.writing,
                                logged: logged[Calendar.current.startOfDay(for: day)] ?? [:],
                                exercise: training.day(on: day).map { ($0, training.state(for: $0)) },
                                openExercise: { exerciseDate = $0.date },
                                open: { entry in if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id) } },
                                add: { slot in swapping = PlanTarget(day: day, slot: slot) },
                                move: { entry in moving = entry },
                                drop: { id, slot in
                                    guard let entry = plan.first(where: { $0.id == id }) else { return false }
                                    guard let moves = PlanMoves.moveTo(entry, day: day, slot: slot, entries: plan) else { return false }
                                    request(moves)
                                    return true
                                },
                                eatOut: { entry in change { try store.skip(day: entry.day, slot: entry.slot) } },
                                remove: { entry in change { try store.removePlanEntry(entry.id) } },
                                week: days,
                                plannedTitle: { other, slot in PlanMoves.entry(plan, day: other, slot: slot)?.title },
                                moveToDay: { entry, other in
                                    if let moves = PlanMoves.moveTo(entry, day: other, slot: entry.slot, entries: plan) { request(moves) }
                                })
                }
                Text("Tap ··· on a meal to move it to another day or swap it. You can also drag a meal to another day. Workouts are recorded by your Apple Watch.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
                    .padding(.horizontal, 4)

                footer(days)

                earlierSection

                if sizeClass != .regular {
                    Button { screen = .ideas } label: {
                        Text(plan.contains { $0.day >= days[0] } ? "More ideas from my larder" : "Fill the empty meals from my larder")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: StyleC.radius)
                                .strokeBorder(Color.accentline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .environment(\.planRows, planRows)
        } }
        .scrollContentBackground(.hidden)
        .clearOfTabBars()
        .sheet(isPresented: $planningBatch) { PlanBatchSheet() }
        .sheet(item: $swapping, onDismiss: openSwapped) { target in
            MealSwapSheet(target: target, current: PlanMoves.entry(store.plan, day: target.day, slot: target.slot)) { entry in
                if let recipe = entry.recipe { swapped = RecipeRoute(recipe: recipe, planEntry: entry.id) }
            }
        }
        .sheet(item: $moving) { entry in
            MoveMealSheet(entry: entry, days: days, plan: store.plan, pantry: store.pantry) { moves in
                moving = nil
                moveNow(moves)
            }
        }
        .confirmationDialog("Clear this week's meals?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear \(WeekPlan.clearable(store.plan, days: WeekPlan.days()).count) meals", role: .destructive) { clearWeek() }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("Meals you haven't logged come out of the plan and off the shopping list. Logged meals stay. You can undo this for 10 seconds.")
        }
        .alert("Use-by before the new day", isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }),
               presenting: pendingMove) { pending in
            Button("Move anyway") { moveNow(pending.moves) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("Some fresh things go off first.\n" + UseByWarning.summary(pending.warnings).joined(separator: "\n"))
        }
    }

    /// Plan my week and Plan a batch are quick actions above the tab bar now (LARD-135); what's
    /// left at the top is the Undo after clearing the week.
    @ViewBuilder
    private func header(_ days: [Date]) -> some View {
        if !cleared.isEmpty { clearedBar }
    }

    /// Below the days: the recipe book, the shopping list and clearing the week, which used to sit in
    /// the header (LARD-135).
    private func footer(_ days: [Date]) -> some View {
        VStack(spacing: 8) {
            shoppingButton
            HStack(spacing: 8) {
                Button { screen = .book } label: {
                    Label("Recipe book", systemImage: "book")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .styleCCard(padding: 0)
                        .contentShape(.rect)
                }
                if !WeekPlan.clearable(store.plan, days: days).isEmpty {
                    Button { confirmingClear = true } label: {
                        Label("Clear the week", systemImage: "trash")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.ink)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .styleCCard(padding: 0)
                            .contentShape(.rect)
                    }
                    .accessibilityHint("Takes this week's meals out of the plan, so you can start again")
                }
            }
            .buttonStyle(.pressable)
        }
    }

    /// "Cleared 9 meals · Undo", for a few seconds after clearing.
    private var clearedBar: some View {
        HStack {
            Text("Cleared \(cleared.count) meal\(cleared.count == 1 ? "" : "s").")
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
            Spacer()
            Button("Undo") {
                let entries = cleared
                cleared = []
                withLarderAnimation { change { try store.restorePlanEntries(entries) } }
            }
            .font(.dm(.subheadline).weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
        .task(id: cleared.map(\.id)) {
            try? await Task.sleep(for: .seconds(10))
            cleared = []
        }
    }

    private func clearWeek() {
        let entries = WeekPlan.clearable(store.plan, days: WeekPlan.days())
        guard !entries.isEmpty else { return }
        withLarderAnimation { change { try store.removePlanEntries(entries.map(\.id)) } }
        cleared = entries
        Feedback.play(.success)
    }

    /// The training plan lives on the Fitness tab (LARD-92); this opens it.
    /// "Move to today" for a missed meal: today's same meal, or nil if the week is too full to make room.
    private func moveToTodayMoves(_ entry: PlanEntry) -> [PlanMove]? {
        PlanMoves.moveTo(entry, day: .now, slot: entry.slot, entries: store.plan)
    }

    /// Moves with the rows sliding to their new places (LARD-81).
    private func moveNow(_ moves: [PlanMove]) {
        Feedback.play(.move)
        withLarderAnimation { change { try store.moveEntries(moves) } }
    }

    /// Moves straight away, or asks first if something fresh goes off before the new day.
    private func request(_ moves: [PlanMove]) {
        guard !moves.isEmpty else { return }
        let warnings = PlanMoves.useByWarnings(moves, entries: store.plan, pantry: store.pantry)
        if warnings.isEmpty {
            moveNow(moves)
        } else {
            pendingMove = PendingMove(moves: moves, warnings: warnings)
        }
    }

    /// The last 14 days, so a meal can be marked cooked afterwards (LARD-70).
    @ViewBuilder
    private var earlierSection: some View {
        let earlier = MealSlot.allCases.flatMap { BackdatedCooking.earlier(store.plan, slot: $0) }
            .sorted { ($0.day, $0.slot) > ($1.day, $1.slot) }
        if !earlier.isEmpty {
            let notMarked = earlier.filter { $0.cookedAt == nil }.count
            DisclosureGroup(isExpanded: $showingEarlier) {
                    ForEach(earlier) { entry in
                        Button {
                            if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id) }
                        } label: {
                            earlierRow(entry)
                        }
                        .buttonStyle(.pressable)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Earlier")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.ink)
                        Text(notMarked == 0 ? "Last 2 weeks · all logged"
                                            : "Last 2 weeks · \(notMarked) not logged")
                            .font(.dm(.caption))
                            .foregroundStyle(notMarked == 0 ? Color.muted : Color.warntext)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                }
                .tint(.ink)
            .padding(.top, 4)
        }
    }

    private func earlierRow(_ entry: PlanEntry) -> some View {
        AdaptiveStack(spacing: 10) {
            Text(entry.day.formatted(.dateTime.weekday(.abbreviated).day()))
                .font(.dm(.subheadline).weight(.semibold).monospacedDigit())
                .foregroundStyle(.muted)
                .frame(minWidth: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink)
                Text("\(entry.slot.label) · \(entry.cookedAt == nil ? "Tap to log" : "Logged")")
                    .font(.dm(.caption))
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
        .accessibilityLabel("\(entry.day.formatted(.dateTime.weekday(.wide).day())) \(entry.slot.singular): \(entry.title). \(entry.cookedAt == nil ? "Not logged" : "Logged")\(entry.recipe?.rating == .up ? ", liked" : entry.recipe?.rating == .down ? ", not liked" : "")")
    }

    /// "Build shopping list · 7 items": updates the list from the plan and opens the Shop tab.
    private var shoppingButton: some View {
        let count = ShoppingPlanner.plan(store.plan, pantry: store.pantry, days: WeekPlan.days()).needs.count
        return Button {
            change { try store.updateShoppingFromPlan() }
            openTab("shop")
        } label: {
            Text(count == 0 ? "Shopping list · nothing to buy" : "Build shopping list · \(count) item\(count == 1 ? "" : "s")")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private func change(_ action: () throws -> Void) {
        do { try action() } catch {
            Feedback.play(.error)
            saveError = "Your plan wasn't changed. Please try again."
        }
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
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Plan · dark") {
    PlanView()
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .environment(ShoppingReminders())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

/// Screens pushed from the Week tab's header.
enum WeekScreen: Hashable {
    case ideas, progress, book
}
