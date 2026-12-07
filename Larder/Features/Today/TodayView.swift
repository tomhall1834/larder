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
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TodayDayView(day: day)
            .id(day)
            .onChange(of: scenePhase) { _, phase in if phase == .active { moveOn() } }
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
        if now != day { day = now }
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
}

private struct TodayDayView: View {
    let day: Date

    @Environment(HealthModel.self) private var health
    @Environment(HouseholdStore.self) private var store
    @Environment(MealSwapModel.self) private var swap
    @SceneStorage("today.showingSettings") private var showingSettings = false
    @State private var route: RecipeRoute?
    @State private var swapping: PlanTarget?
    @State private var exerciseDate: Date?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The ring grows with the text inside it, up to a size that still fits the folded Duo.
    @ScaledMetric(relativeTo: .title) private var ringSize = 128.0
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \GoalRecord.createdAt, order: .reverse) private var goals: [GoalRecord]
    @Query private var logged: [FoodLogEntry]
    /// Just deleted, for a few seconds' Undo (LARD-105).
    @State private var deleted: FoodLogEntry?
    @SceneStorage("today.showingGoal") private var showingGoal = false
    @SceneStorage("today.showingLog") private var showingLog = false
    @Environment(\.modelContext) private var context

    init(day: Date) {
        self.day = day
        let range = FoodLogDay.range(for: day)
        let start = range.lowerBound, end = range.upperBound
        _logged = Query(filter: #Predicate<FoodLogEntry> { $0.loggedAt >= start && $0.loggedAt < end },
                        sort: \.loggedAt)
    }

    private var goal: GoalRecord? { goals.first }
    /// Today's target from today's Watch burn (LARD-110); the saved target until there's data.
    private var target: TodayTarget? {
        goal.map { CalorieTarget.today($0.todayGoal, activeKcal: health.snapshot.todayActiveKcal) }
    }
    private var eaten: Int { logged.reduce(0) { $0 + $1.kcal } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 14) { ringCard; tiles; WaterCard(day: day); macros; progressLink }
                            VStack(alignment: .leading, spacing: 14) { todayPlan; loggedList; note }
                        }
                    } else {
                        ringCard
                        tiles
                        WaterCard(day: day)
                        macros
                        todayPlan
                        loggedList
                        progressLink
                        note
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .background(Color.bg)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if let deleted { deletedBar(deleted).padding(.top, 8) }
                    logButton
                }
                .background(Color.bg)
            }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await health.refresh() }
            .sheet(isPresented: $showingGoal) { GoalView() }
            .sheet(isPresented: $showingLog) { LogFoodView() }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(item: $swapping) { target in
                MealSwapSheet(target: target, current: PlanMoves.entry(store.plan, day: target.day, slot: target.slot))
            }
            .navigationDestination(item: $route) { RecipeView(route: $0) }
            .navigationDestination(item: $exerciseDate) { TrainingDayScreen(date: $0) }
        }
        .task { await health.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh() } }
        }
    }

    // MARK: Header

    private var header: some View {
        ScreenHeader {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
                Text("\(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Locale(identifier: "en_GB")))) · \(healthLine)")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
        } actions: {
            Button { showingGoal = true } label: {
                HeaderIcon(systemName: "target")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(goal == nil ? "Set your goal" : "Edit your goal")
            Button { showingSettings = true } label: {
                HeaderIcon(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    /// The tab's main action, pinned above the tab bar within thumb reach, like Week's shopping
    /// button (LARD-91).
    private var logButton: some View {
        Button { showingLog = true } label: {
            Label("Log food", systemImage: "plus")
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
        // Capped so it can't cover the day at the largest text sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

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
                          openExercise: { exerciseDate = $0.date })
        }
    }

    // MARK: Ring

    @ViewBuilder
    private var ringCard: some View {
        if let goal {
            let target = CalorieTarget.today(goal.todayGoal, activeKcal: health.snapshot.todayActiveKcal)
            let balance = DayBalance(target: target.kcal, eaten: eaten)
            AdaptiveStack(spacing: 20) {
                ZStack {
                    Circle().stroke(Color.linesoft, lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: balance.ringFraction)
                        .stroke(Color.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.snappy, value: eaten)
                    VStack(spacing: 0) {
                        Text(balance.amount.formatted())
                            .font(.system(.title, design: .rounded, weight: .heavy))
                            .foregroundStyle(.ink)
                            .contentTransition(.numericText())
                        Text(balance.label)
                            .font(.caption)
                            .foregroundStyle(.muted)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(18)
                }
                .frame(width: min(ringSize, 240), height: min(ringSize, 240))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(balance.spokenLabel)

                breakdown(TargetBreakdown(target, eaten: eaten))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .background(Color.surface, in: .rect(cornerRadius: 20))
        } else {
            Button { showingGoal = true } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SET YOUR GOAL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.onaccent.opacity(0.7))
                    Text("Get a daily calorie target")
                        .font(.system(.title2, design: .rounded, weight: .heavy))
                        .foregroundStyle(Color.onaccent)
                    Text("Worked out from Apple Health and your usual activity, at a pace you choose.")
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
    }

    /// The sum behind the ring, so the numbers can be followed (Tommy, 07/12).
    private func breakdown(_ breakdown: TargetBreakdown) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(breakdown.lines.enumerated()), id: \.offset) { index, line in
                if line.isTotal { Divider().overlay(Color.linesoft) }
                GridRow {
                    Text(line.label)
                        .font(line.isTotal ? .subheadline.weight(.semibold) : .caption)
                        .foregroundStyle(line.isTotal ? Color.ink : Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(TargetBreakdown.text(line, isFirst: index == 0))
                        .font((line.isTotal ? Font.subheadline.weight(.semibold) : .caption).monospacedDigit())
                        .foregroundStyle(line.isTotal ? Color.ink : Color.ink2)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Activity

    private var tiles: some View {
        AdaptiveStack(spacing: 10) {
            tile("Active (Watch)",
                 value: health.snapshot.todayActiveKcal.map { "\(Int($0.rounded()).formatted()) kcal" } ?? "–",
                 detail: GoalText.activeTileDetail(target))
            tile("Exercise",
                 value: health.snapshot.todayWorkout.map { "\($0.minutes) min" } ?? "–",
                 detail: health.snapshot.todayWorkout?.name ?? "No workouts yet")
        }
        .overlay {
            if health.status == .notAsked {
                Button { Task { await health.connect() } } label: {
                    Label("Connect Apple Health", systemImage: "heart.text.square")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.surface.opacity(0.94), in: .rect(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func tile(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.muted)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.ink)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.muted)
                .lineLimit(typeSize.isAccessibilitySize ? 8 : 2, reservesSpace: !typeSize.isAccessibilitySize)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.surface, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    // MARK: Macros

    @ViewBuilder
    private var macros: some View {
        if let goal {
            let targets = CalorieTarget.macros(targetKcal: target?.kcal ?? goal.dailyTargetKcal)
            let protein = logged.reduce(0) { $0 + $1.proteinG }
            let carbs = logged.reduce(0) { $0 + $1.carbsG }
            let fat = logged.reduce(0) { $0 + $1.fatG }
            VStack(spacing: 12) {
                macroBar("Protein", eaten: protein, target: targets.protein)
                macroBar("Carbs", eaten: carbs, target: targets.carbs)
                macroBar("Fat", eaten: fat, target: targets.fat)
            }
            .padding(16)
            .background(Color.surface, in: .rect(cornerRadius: 16))
        }
    }

    private func macroBar(_ name: String, eaten: Double, target: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AdaptiveStack(spacing: 0) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.ink)
                Spacer(minLength: 8)
                Text("\(Int(eaten.rounded())) / \(target) g")
                    .font(.subheadline.monospacedDigit())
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

    // MARK: Logged

    private var loggedList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LOGGED")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.muted)
            VStack(spacing: 0) {
                if logged.isEmpty {
                    Text("Nothing logged yet today. Tap Log food to add something.")
                        .font(.subheadline)
                        .foregroundStyle(.muted)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
                ForEach(logged) { entry in
                    AdaptiveStack(spacing: 12) {
                        if let photo = entry.photoJPEG {
                            MealThumbnail(data: photo)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.ink)
                            Text(entry.detail)
                                .font(.caption)
                                .foregroundStyle(.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Stacked under the name at large sizes, so it needs its unit.
                        HStack(spacing: 0) {
                            Text(typeSize.isAccessibilitySize ? "\(entry.kcal.formatted()) kcal" : entry.kcal.formatted())
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.ink)
                            // In sight, not only on a long press (LARD-105).
                            Menu {
                                entryActions(entry)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.muted)
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                            .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 52)
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                    .contentShape(.rect)
                    .accessibilityElement(children: .combine)
                    .contextMenu { entryActions(entry) }
                    .accessibilityAction(named: "Delete") { delete(entry) }
                    if entry.id != logged.last?.id { Divider().overlay(Color.linesoft) }
                }
            }
            .padding(.horizontal, 14)
            .background(Color.surface, in: .rect(cornerRadius: 16))
        }
    }

    @ViewBuilder
    private func entryActions(_ entry: FoodLogEntry) -> some View {
        if entry.source != UsualBook.logSource {
            Button("Save as a usual", systemImage: "star") { saveAsUsual(entry) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { delete(entry) }
    }

    /// "Deleted Weetabix · Undo", for a few seconds after a delete.
    private func deletedBar(_ entry: FoodLogEntry) -> some View {
        HStack {
            Text("Deleted \(entry.name).")
                .font(.subheadline)
                .foregroundStyle(.ink)
                .lineLimit(2)
            Spacer()
            Button("Undo") { undoDelete() }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .background(Color.accenttint, in: .rect(cornerRadius: 12))
        .padding(.horizontal, 20)
        .task(id: ObjectIdentifier(entry)) {
            try? await Task.sleep(for: .seconds(8))
            if deleted === entry { deleted = nil }
        }
    }

    private func undoDelete() {
        guard let entry = deleted else { return }
        deleted = nil
        context.insert(entry)
        do { try context.save() } catch { context.rollback(); return }
        Task { _ = await health.save(entry) }
    }

    private func saveAsUsual(_ entry: FoodLogEntry) {
        let usuals = (try? context.fetch(FetchDescriptor<Usual>())) ?? []
        if let usual = UsualBook.save(entry: entry, into: usuals) { context.insert(usual) }
        try? context.save()
    }

    private func delete(_ entry: FoodLogEntry) {
        let healthID = entry.healthID
        let copy = entry.copy()
        withLarderAnimation { context.delete(entry) }
        do { try context.save() } catch { context.rollback(); return }
        deleted = copy
        Task { await health.remove(healthID: healthID) }
    }

    /// Progress is also on the Week tab; the design reaches it from Today too.
    private var progressLink: some View {
        NavigationLink {
            ProgressScreen()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Progress")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.ink)
                    Text("Weekly averages and check-ins")
                        .font(.caption)
                        .foregroundStyle(.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(Color.surface, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens your weekly averages")
    }

    private var note: some View {
        Text(GoalText.todayNote)
            .font(.footnote)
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
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Today · dark") {
    TodayView()
        .environment(HealthModel.preview())
        .environment(HouseholdStore.preview(withPlan: true))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Today · no goal") {
    TodayView()
        .environment(HealthModel.preview(HealthSnapshot()))
        .environment(HouseholdStore.preview())
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .modelContainer(PrivateStore.preview(withGoal: false, withLogs: false))
}

/// The meal photo on a logged row (LA-6), decoded small and off the main thread.
private struct MealThumbnail: View {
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
        .modelContainer(PrivateStore.preview())
        .dynamicTypeSize(.accessibility5)
}
