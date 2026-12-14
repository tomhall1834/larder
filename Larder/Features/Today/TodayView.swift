import SwiftData
import SwiftUI

/// Today, the home tab (LARD-90): calories left against the daily target, activity from
/// Apple Health (for information only: it doesn't add to the target), macros, today's meals and
/// session, and what's logged. Unfolded, the plan and the logged list sit beside the numbers.
///
/// The day moves on at midnight even if the app stays open (LARD-110): before, the food log was
/// fixed to the day the tab was first made, so yesterday's food counted as eaten until a relaunch.
struct TodayView: View {
    @State private var day = FoodLogDay.start(of: .now)
    /// 0 is today; ‹ steps back a day (Tommy, 09/12).
    @Environment(TodayNavigation.self) private var navigation
    private var daysBack: Int {
        get { navigation.daysBack }
        nonmutating set { navigation.daysBack = newValue }
    }
    /// Back to today after a while away, so the app never opens on an old day.
    @State private var leftAt: Date?
    @Environment(\.scenePhase) private var scenePhase

    private var shown: Date { FoodLogDay.day(daysBack, before: day) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Changing day slides the old one out and the new one in (Tommy, 09/12).
            TodayDayView(day: shown, today: day, daysBack: Binding(get: { navigation.daysBack },
                                                                   set: { navigation.show(daysBack: $0) }))
                .id(shown)
                .transition(navigation.transition(reduceMotion: reduceMotion))
        }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    if let leftAt, Date.now.timeIntervalSince(leftAt) > 30 * 60 { daysBack = 0 }
                    leftAt = nil
                    moveOn()
                case .background: leftAt = .now
                default: break
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                moveOn()
            }
            .task(id: day) {
                // Wakes just after midnight while the app is open.
                try? await Task.sleep(for: .seconds(max(1, FoodLogDay.range(for: day).upperBound.timeIntervalSinceNow + 1)))
                moveOn()
            }
    }

    private func moveOn() {
        let now = FoodLogDay.start(of: .now)
        guard now != day else { return }
        // A past day stays on screen when midnight passes; today moves on.
        if daysBack > 0 {
            daysBack = min(daysBack + FoodLogDay.daysBack(from: day, to: now), FoodLogDay.daysBack)
        }
        day = now
    }
}

/// The day the Today tab shows: midnight to midnight in the phone's time zone. Pure, so it's tested.
enum FoodLogDay {
    static func start(of date: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: date) }

    static func range(for date: Date, calendar: Calendar = .current) -> Range<Date> {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return start..<end
    }

    static func entries(_ all: [FoodLogEntry], on date: Date, calendar: Calendar = .current) -> [FoodLogEntry] {
        let range = range(for: date, calendar: calendar)
        return all.filter { range.contains($0.loggedAt) }
    }

    // MARK: Past days (Tommy, 09/12)

    /// How far back Today's ‹ goes.
    static let daysBack = 365

    /// The day `days` before `today`.
    static func day(_ days: Int, before today: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: today)) ?? today
    }

    /// Whole days from `date` back to `today`, never below 0.
    static func daysBack(from date: Date, to today: Date, calendar: Calendar = .current) -> Int {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: today)).day ?? 0
        return min(max(days, 0), daysBack)
    }

    /// When food logged for a day goes in: now for today; otherwise that day at the meal's usual
    /// time (snacks at 15:00), so a forgotten breakfast lands on the right day and in Health.
    static func logTime(on day: Date, meal: Meal, now: Date = .now, calendar: Calendar = .current) -> Date {
        guard !calendar.isDate(day, inSameDayAs: now) else { return now }
        let hour: Int
        switch meal {
        case .breakfast: hour = MealSlot.breakfast.hour
        case .lunch: hour = MealSlot.lunch.hour
        case .dinner: hour = MealSlot.dinner.hour
        case .snack: hour = 15
        }
        let time = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return min(time, now)
    }

    /// "Today", "Yesterday", or the weekday.
    static func title(for day: Date, today: Date, calendar: Calendar = .current) -> String {
        switch daysBack(from: day, to: today, calendar: calendar) {
        case 0: "Today"
        case 1: "Yesterday"
        default: day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB")))
        }
    }
}

private struct TodayDayView: View {
    let day: Date
    let today: Date
    @Binding var daysBack: Int
    private var isToday: Bool { daysBack == 0 }
    @State private var pickingDay = false

    @Environment(HealthModel.self) private var health
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var swap
    @State private var route: RecipeRoute?
    /// The meal just swapped in, opened once the swap sheet has gone (Tommy, 09/12).
    @State private var swapped: RecipeRoute?

    private func openSwapped() {
        guard let swapped else { return }
        self.swapped = nil
        route = swapped
    }
    @State private var swapping: PlanTarget?
    @State private var exerciseDate: Date?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The ring grows with the text inside it, up to a size that still fits the folded Duo.
    @ScaledMetric(relativeTo: .title) private var ringSize = 128.0
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \GoalRecord.createdAt, order: .reverse) private var goals: [GoalRecord]
    @Query private var logged: [FoodLogEntry]
    @Environment(\.openTab) private var openTab
    @Environment(QuickActions.self) private var quickActions
    @SceneStorage("today.showingLog") private var showingLog = false
    /// Snack from the quick actions: the log sheet set to snacks (LARD-135).
    @State private var showingSnack = false
    /// The balance behind the ring (LARD-138), and Log food set to one meal.
    @State private var showingBalance = false
    @State private var loggingMeal: Meal?
    @Environment(\.modelContext) private var context

    init(day: Date, today: Date, daysBack: Binding<Int>) {
        self.day = day
        self.today = today
        _daysBack = daysBack
        let range = FoodLogDay.range(for: day)
        let start = range.lowerBound, end = range.upperBound
        _logged = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start && $0.loggedAt < end },
                        sort: \.loggedAt)
    }

    private var goal: GoalRecord? { goals.first }
    /// Today's target from today's Watch burn (LARD-110); the saved target until there's data,
    /// and on past days.
    private var target: TodayTarget? {
        goal.map { CalorieTarget.today($0.todayGoal, activeKcal: activeKcal) }
    }
    /// Today from the Watch so far; a past day from Health's total for that day (Tommy, 14/12).
    private var activeKcal: Double? {
        if isToday { return health.snapshot.todayActiveKcal }
        return health.snapshot.dailyActive.first { Calendar.current.isDate($0.date, inSameDayAs: day) }?.value
    }
    /// The day's workouts from Health, for the Exercise tile.
    private var dayWorkouts: [WorkoutRecord] {
        health.snapshot.workouts.filter { Calendar.current.isDate($0.start, inSameDayAs: day) }
    }
    private var eaten: Int { logged.reduce(0) { $0 + $1.kcal } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 14) { ringCard; mealCards }
                            VStack(alignment: .leading, spacing: 14) { todayPlan; WaterCard(day: day); note }
                        }
                    } else {
                        ringCard
                        mealCards
                        todayPlan
                        WaterCard(day: day)
                        note
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .clearOfTabBars()
            .background(Color.bg)
            .simultaneousGesture(daySwipe)
            .titleBand(FoodLogDay.title(for: day, today: today), subtitle: subtitle) { dayButtons }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $pickingDay) { dayPicker }
            .onQuickAction([.logFood, .snack, .cookedIt]) { action in
                switch action {
                case .logFood:
                    // A widget's Log button opens Log food set to its meal (Tommy, 10/12).
                    if let meal = LarderNotifications.shared.takeLogMeal() { loggingMeal = meal } else { showingLog = true }
                case .snack: showingSnack = true
                default:
                    // "Log it" on a meal notification (LARD-139): that meal's recipe with the sheet open.
                    let id = LarderNotifications.shared.takeLogEntry()
                    if let entry = store.plan.first(where: { $0.id == id }) ?? PlanMoves.entry(store.plan, day: .now, slot: .dinner),
                       let recipe = entry.recipe {
                        route = RecipeRoute(recipe: recipe, planEntry: entry.id, startCooking: true)
                    }
                }
            }
            .sheet(isPresented: $showingSnack) { LogFoodView(method: .search, meal: .snack, day: day) }
            .sheet(item: $loggingMeal) { meal in LogFoodView(method: .search, meal: meal, day: day) }
            .sheet(isPresented: $showingBalance) { balanceSheet }
            .refreshable { await health.refresh() }
            .sheet(isPresented: $showingLog) { LogFoodView(day: day) }
            .sheet(item: $swapping, onDismiss: openSwapped) { target in
                MealSwapSheet(target: target, current: PlanMoves.entry(store.plan, day: target.day, slot: target.slot)) { entry in
                    if let recipe = entry.recipe { swapped = RecipeRoute(recipe: recipe, planEntry: entry.id) }
                }
            }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .navigationDestination(item: $exerciseDate) { TrainingDayScreen(date: $0) }
        }
        .task { await health.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh() } }
        }
    }

    // MARK: Past days (Tommy, 09/12)

    private var subtitle: String {
        let date = day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))
        if isToday { return "\(date) · \(healthLine)" }
        // "Monday" is already the title, so just the date under it.
        return FoodLogDay.daysBack(from: day, to: today) > 1
            ? day.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB"))) : date
    }

    /// ‹ for the day before, › for the day after, and Today to come back. Tapping the date in the
    /// middle picks one from a calendar.
    private var dayButtons: some View {
        HStack(spacing: 2) {
            Button { step(1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .disabled(daysBack >= FoodLogDay.daysBack)
            .accessibilityLabel("Day before")
            Button { pickingDay = true } label: {
                Image(systemName: "calendar").frame(width: 36, height: 44)
            }
            .accessibilityLabel("Pick a day")
            if isToday {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).hidden()
            } else {
                Button { step(-1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Day after")
            }
        }
        .font(.dm(.headline).weight(.semibold))
        .foregroundStyle(Color.onband)
        .buttonStyle(.pressable)
    }

    private func step(_ days: Int) {
        let next = min(max(daysBack + days, 0), FoodLogDay.daysBack)
        guard next != daysBack else { return }
        Feedback.play(.tick)
        daysBack = next
    }

    /// A sideways swipe moves a day, as the arrows do: right for the day before.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { drag in
                let x = drag.translation.width, y = drag.translation.height
                guard abs(x) > 80, abs(x) > abs(y) * 2 else { return }
                step(x > 0 ? 1 : -1)
            }
    }

    private var dayPicker: some View {
        NavigationStack {
            VStack(spacing: 12) {
                DatePicker("Day", selection: Binding(
                    get: { day },
                    set: { picked in
                        daysBack = FoodLogDay.daysBack(from: picked, to: today)
                        pickingDay = false
                    }),
                    in: FoodLogDay.day(FoodLogDay.daysBack, before: today)...today,
                    displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(.accent)
                if !isToday {
                    Button("Back to today") { daysBack = 0; pickingDay = false }
                        .buttonStyle(.styleCFilled)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .background(Color.bg)
            .navigationTitle("Pick a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingDay = false } }
            }
        }
        .tint(.accent)
        .presentationDetents([.large])
    }

    /// Food logged from a past day goes in on that day.
    private var logTime: (Meal) -> Date { { FoodLogDay.logTime(on: day, meal: $0) } }

    private var healthLine: String {
        switch health.status {
        case .unavailable: "Apple Health isn't available"
        case .notAsked: "Apple Health not connected"
        case .asked: health.snapshot.isEmpty ? "No Apple Health data yet" : "Apple Health connected"
        }
    }

    // MARK: Today's plan

    private var todayPlan: some View {
        let today = day
        return WithTraining(dates: [today]) { training in
            TodayPlanCard(entries: MealSlot.allCases.map { PlanMoves.entry(store.plan, day: today, slot: $0) },
                          pantry: store.pantry, writing: swap.writing,
                          exercise: training.day(on: today).map { ($0, training.state(for: $0)) },
                          logged: Dictionary(grouping: logged.compactMap { entry in
                              MealSlot(rawValue: entry.meal).map { ($0, entry) } }, by: \.0).mapValues { $0.map(\.1) },
                          open: { entry in if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id) } },
                          swap: { swapping = PlanTarget(day: today, slot: $0) },
                          cook: { entry in
                              if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id, startCooking: true) }
                          },
                          openExercise: { exerciseDate = $0.date },
                          showsMeals: false, isToday: isToday)
        }
    }

    // MARK: Ring

    /// The ring and the macros; tapping it opens today's balance (LARD-138).
    @ViewBuilder
    private var ringCard: some View {
        if let goal {
            let target = CalorieTarget.today(goal.todayGoal, activeKcal: activeKcal)
            let balance = DayBalance(target: target.kcal, eaten: eaten)
            Button { showingBalance = true } label: {
                AdaptiveStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(Color.accenttint, lineWidth: 11)
                        Circle()
                            .trim(from: 0, to: balance.ringFraction)
                            .stroke(Color.accent, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.snappy, value: eaten)
                        VStack(spacing: 0) {
                            Text(balance.amount.formatted())
                                .font(.serif(.title2))
                                .foregroundStyle(.ink)
                                .contentTransition(.numericText())
                            Text(balance.label)
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(14)
                    }
                    .frame(width: min(ringSize * 0.82, 200), height: min(ringSize * 0.82, 200))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(balance.spokenLabel)
                    VStack(alignment: .leading, spacing: 8) {
                        macroRows
                        if !isToday {
                            Text("\(eaten.formatted()) kcal logged of \(target.kcal.formatted())")
                                .font(.dm(.caption))
                                .foregroundStyle(.muted)
                        }
                        Text(isToday ? "Tap for today's balance" : "Tap for the day's balance")
                            .font(.dm(.caption).weight(.bold))
                            .foregroundStyle(.accenttext)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .styleCCard(padding: 0)
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityHint(isToday ? "Shows what you've burned and eaten today" : "Shows what you burned and ate that day")
        } else {
            Button { openTab("settings"); quickActions.send(.editGoal) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SET YOUR GOAL")
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(Color.onaccent.opacity(0.7))
                    Text("Get a daily calorie target")
                        .font(.serif(.title2))
                        .foregroundStyle(Color.onaccent)
                    Text("Worked out from Apple Health and your usual activity, at a pace you choose.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(Color.onaccent.opacity(0.85))
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Color.hero, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
            }
            .buttonStyle(.pressable)
        }
    }

    // MARK: Activity

    private var tiles: some View {
        AdaptiveStack(spacing: 10) {
            tile("Active (Watch)",
                 value: activeKcal.map { "\(Int($0.rounded()).formatted()) kcal" } ?? "–",
                 detail: isToday ? GoalText.activeTileDetail(target) : "That day, from Apple Health")
            // Opens the day's training, where each Health workout opens its breakdown (LARD-113).
            Button { exerciseDate = day } label: {
                Group {
                if isToday {
                    tile("Exercise",
                         value: health.snapshot.todayWorkout.map { "\($0.minutes) min" } ?? "–",
                         detail: health.snapshot.todayWorkout?.name ?? "No workouts yet")
                } else {
                    let minutes = dayWorkouts.reduce(0) { $0 + $1.minutes }
                    tile("Exercise",
                         value: dayWorkouts.isEmpty ? "–" : "\(minutes) min",
                         detail: dayWorkouts.first?.name ?? (dayWorkouts.isEmpty ? "No workouts" : "Workout"))
                }
                }
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityHint(isToday ? "Shows today's training" : "Shows that day's training")
        }
        .overlay {
            if health.status == .notAsked {
                Button { Task { await health.connect() } } label: {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.surface.opacity(0.94), in: .rect(cornerRadius: StyleC.radius))
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private func tile(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.dm(.caption))
                .foregroundStyle(.muted)
            Text(value)
                .font(.dm(.headline).monospacedDigit())
                .foregroundStyle(.ink)
            Text(detail)
                .font(.dm(.caption))
                .foregroundStyle(.muted)
                .lineLimit(typeSize.isAccessibilitySize ? 8 : 2, reservesSpace: !typeSize.isAccessibilitySize)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .styleCCard(padding: 0)
        .accessibilityElement(children: .combine)
    }

    // MARK: Macros

    @ViewBuilder
    private var macroRows: some View {
        if let goal {
            let targets = CalorieTarget.macros(targetKcal: target?.kcal ?? goal.dailyTargetKcal)
            macroBar("Protein", eaten: logged.reduce(0) { $0 + $1.proteinG }, target: targets.protein)
            macroBar("Carbs", eaten: logged.reduce(0) { $0 + $1.carbsG }, target: targets.carbs)
            macroBar("Fat", eaten: logged.reduce(0) { $0 + $1.fatG }, target: targets.fat)
        }
    }

    /// Today's balance (LARD-138, canvas "Balance"): burned and eaten, the "if I eat" helper, and the
    /// Watch's numbers.
    private var balanceSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let goal {
                        let target = CalorieTarget.today(goal.todayGoal, activeKcal: activeKcal)
                        let energy = EnergyBalance(goal: goal.todayGoal, target: target, eaten: eaten)
                        // The chart first (Tommy, 14/12), then the numbers behind it.
                        EnergyDayChart(day: EnergyDay(date: day, balance: energy, logged: !logged.isEmpty, isToday: isToday))
                            .padding(16)
                            .styleCCard(padding: 0)
                        EnergyBalanceView(balance: energy, day: day, isToday: isToday)
                            .padding(16)
                            .styleCCard(padding: 0)
                    }
                    tiles
                }
                .padding(20)
            }
            .background(Color.bg)
            .navigationTitle(isToday ? "Today's balance" : "\(FoodLogDay.title(for: day, today: today))'s balance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pinnedConfirm) { Button("Done") { showingBalance = false } }
            }
            .navigationDestination(item: $exerciseDate) { TrainingDayScreen(date: $0) }
        }
        .tint(.accent)
        .presentationDetents([.medium, .large])
    }

    // MARK: Meals

    /// Breakfast, lunch and dinner as cards, each with Log it (LARD-138).
    private var mealCards: some View {
        let today = day
        let entries = Dictionary(uniqueKeysWithValues: MealSlot.allCases.compactMap { slot in
            PlanMoves.entry(store.plan, day: today, slot: slot).map { (slot, $0) }
        })
        return TodayMealCards(
            entries: entries,
            logged: Dictionary(grouping: logged.compactMap { entry in
                MealSlot(rawValue: entry.meal).map { ($0, entry) } }, by: \.0).mapValues { $0.map(\.1) },
            writing: swap.writing,
            open: { entry in if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id) } },
            logIt: { logPlanned($0) },
            cook: { entry in
                if let recipe = entry.recipe { route = RecipeRoute(recipe: recipe, planEntry: entry.id, startCooking: true) }
            },
            log: { loggingMeal = Meal(rawValue: $0.rawValue) },
            plan: { swapping = PlanTarget(day: today, slot: $0) },
            snacks: logged.filter { $0.meal == Meal.snack.rawValue },
            logSnack: { showingSnack = true })
    }

    /// "Log it" on a planned meal: one portion, at the time it's tapped, written to Health too.
    private func logPlanned(_ entry: PlanEntry) {
        guard let recipe = entry.recipe,
              let log = BackdatedCooking.logEntry(for: recipe, slot: entry.slot, at: logTime(Meal(rawValue: entry.slot.rawValue) ?? .dinner)) else { return }
        log.source = "Planned"
        withLarderAnimation { context.insert(log) }
        do { try context.save() } catch { context.rollback(); Feedback.play(.error); return }
        Feedback.play(.tick)
        Task { _ = await health.save(log) }
    }

    private func macroBar(_ name: String, eaten: Double, target: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveStack(spacing: 0) {
                Text(name)
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.ink)
                Spacer(minLength: 8)
                Text("\(Int(eaten.rounded())) / \(target) g")
                    .font(.dm(.subheadline).monospacedDigit())
                    .foregroundStyle(.muted)
            }
            GeometryReader { proxy in
                Capsule().fill(Color.linesoft)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.accent)
                            .frame(width: proxy.size.width * min(1, eaten / Double(max(target, 1))))
                    }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(Int(eaten.rounded())) of \(target) grams")
    }

    /// Progress is also on the Week tab; the design reaches it from Today too.
    private var note: some View {
        Text(GoalText.todayNote)
            .font(.dm(.footnote))
            .foregroundStyle(.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("Today · light") {
    TodayView()
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Today · dark") {
    TodayView()
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Today · no goal") {
    TodayView()
        .environment(HealthModel.preview(HealthSnapshot()))
        .environment(HouseholdStore.preview())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview(withGoal: false, withLogs: false))
}

/// The meal photo on a logged row (LA-6), decoded small and off the main thread.
struct MealThumbnail: View {
    let data: Data
    @State private var image: UIImage?

    var body: some View {
        Color.seg
            .frame(width: 40, height: 40)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
            .task(id: data) {
                image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 120, height: 120))
            }
    }
}

#Preview("Today · largest text") {
    TodayView()
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(TodayNavigation())
        .modelContainer(PrivateStore.preview())
        .dynamicTypeSize(.accessibility5)
}
