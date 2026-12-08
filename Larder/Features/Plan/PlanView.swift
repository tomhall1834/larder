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
    /// "Plan my week" (LARD-74). Kept here so the draft survives folding and unfolding.
    @State private var weekDraft = WeekDraftModel()
    @State private var planningWeek = false
    @State private var planningBatch = false
    @State private var acceptedCount: Int?
    /// "Clear the week" (LARD-99): asking first, then what was cleared, for Undo.
    @State private var confirmingClear = false
    @State private var cleared: [PlanEntry] = []
    @AppStorage(PlanFromStock.key) private var planFromStock = false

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
            if weekDraft.phase == .setup { weekDraft.options.fromStock = true }
            planningWeek = true
        }
        .sheet(isPresented: $planningWeek) {
            PlanWeekView(model: weekDraft) { count in acceptedCount = count }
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
        let missed = PlanMoves.missed(plan)
        return WithTraining(dates: days) { training in ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header(days)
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
                                remove: { entry in change { try store.removePlanEntry(entry.id) } })
                }
                Text("Tap the arrows to swap a meal. Drag a meal to another day, or touch and hold it for Move to. Workouts are recorded by your Apple Watch.")
                    .font(.footnote)
                    .foregroundStyle(.muted)
                    .padding(.horizontal, 4)

                // Batches to make, and made ones ready for meals (prep and bake, Tommy 07/12).
                PrepBakeCard()

                earlierSection

                if sizeClass != .regular {
                    Button { screen = .ideas } label: {
                        Text(plan.contains { $0.day >= days[0] } ? "More ideas from my larder" : "Fill the empty meals from my larder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.accenttext)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay(RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.accentline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .environment(\.planRows, planRows)
        } }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) { shoppingButton }
        .sheet(isPresented: $planningBatch) { PlanBatchSheet() }
        .sheet(item: $swapping) { target in
            MealSwapSheet(target: target, current: PlanMoves.entry(store.plan, day: target.day, slot: target.slot))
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
            Text("Meals you haven't cooked come out of the plan and off the shopping list. Cooked meals stay. You can undo this for 10 seconds.")
        }
        .alert("Use-by before the new day", isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }),
               presenting: pendingMove) { pending in
            Button("Move anyway") { moveNow(pending.moves) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("Some fresh things go off first.\n" + UseByWarning.summary(pending.warnings).joined(separator: "\n"))
        }
    }

    private func header(_ days: [Date]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScreenHeader {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Week")
                        .font(.larderTitle)
                        .foregroundStyle(.ink)
                    Text("For 2 · \(WeekPlan.rangeText(days))")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                }
            } actions: {
                Button { screen = .book } label: {
                    HeaderIcon(systemName: "book")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Recipe book")
                Button { screen = .progress } label: {
                    HeaderIcon(systemName: "chart.line.uptrend.xyaxis")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Progress")
                trainingMenu
            }
            // Plan a batch sits beside Plan my week (Tommy, 08/12). If the three don't fit, Clear drops its word.
            ViewThatFits(in: .horizontal) {
                planButtons(days, squeeze: 0)
                planButtons(days, squeeze: 1)
                planButtons(days, squeeze: 2)
            }
            .buttonStyle(.plain)
            if !cleared.isEmpty { clearedBar }
        }
    }

    /// squeeze 0: every label. 1: Clear is just its icon. 2: and Plan a batch says "Batch".
    /// Plan my week never shortens.
    private func planButtons(_ days: [Date], squeeze: Int) -> some View {
        HStack(spacing: 8) {
            Button { planningWeek = true } label: {
                Label("Plan my week", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.onaccent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.hero, in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
            }
            .accessibilityHint("Drafts the week's meals for you to check before they go in the plan")
            Button { planningBatch = true } label: {
                Label(squeeze >= 2 ? "Batch" : "Plan a batch", systemImage: "frying.pan")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.surface, in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
            }
            .accessibilityLabel("Plan a batch")
            .accessibilityHint("Plan a loaf, a pot of soup or a tray bake to make ahead")
            if !WeekPlan.clearable(store.plan, days: days).isEmpty {
                Button { confirmingClear = true } label: {
                    Group {
                        if squeeze >= 1 {
                            Image(systemName: "trash")
                        } else {
                            Label("Clear", systemImage: "trash").fixedSize()
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.surface, in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
                }
                .accessibilityLabel("Clear the week")
                .accessibilityHint("Takes this week's meals out of the plan, so you can start again")
            }
        }
        .buttonStyle(.plain)
    }

    /// "Cleared 9 meals · Undo", for a few seconds after clearing.
    private var clearedBar: some View {
        HStack {
            Text("Cleared \(cleared.count) meal\(cleared.count == 1 ? "" : "s").")
                .font(.subheadline)
                .foregroundStyle(.ink)
            Spacer()
            Button("Undo") {
                let entries = cleared
                cleared = []
                withLarderAnimation { change { try store.restorePlanEntries(entries) } }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: 12))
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
    private var trainingMenu: some View {
        Button { openTab("fitness") } label: {
            HeaderIcon(systemName: "figure.strengthtraining.traditional")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Training plan")
        .accessibilityHint("Opens the Fitness tab")
    }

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
                        .buttonStyle(.plain)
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
            .padding(.top, 4)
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
                Text("\(entry.slot.label) · \(entry.cookedAt == nil ? "Tap to mark cooked" : "Cooked")")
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
        .accessibilityLabel("\(entry.day.formatted(.dateTime.weekday(.wide).day())) \(entry.slot.singular): \(entry.title). \(entry.cookedAt == nil ? "Not marked cooked" : "Cooked")\(entry.recipe?.rating == .up ? ", liked" : entry.recipe?.rating == .down ? ", not liked" : "")")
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
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

/// Screens pushed from the Week tab's header.
enum WeekScreen: Hashable {
    case ideas, progress, book
}
