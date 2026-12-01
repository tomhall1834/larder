import SwiftData
import SwiftUI

/// This week's training, as in the "Fitness plan · week" design. Done comes from Apple Health
/// or "Mark as done"; missed sessions move without stacking hard days. Unfolded, the chosen
/// day's workout sits beside the week.
struct FitnessView: View {
    @Environment(HealthModel.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    /// The open day (seconds since 1970), kept across fold and unfold. 0 means none.
    @SceneStorage("fitness.openDay") private var openDay: Double = 0
    @SceneStorage("fitness.showingProgress") private var showingProgress = false
    @State private var confirmingRestart = false

    private var record: FitnessPlanRecord? { plans.first }
    private var sessions: Int { record?.sessionsPerWeek ?? TrainingPlanner.defaultSessions }
    private var weekNumber: Int { TrainingPlanner.weekNumber(planStart: record?.startDate ?? .now, on: .now) }
    private var marked: Set<Date> { Set(marks.map(\.day)) }

    private var week: [PlannedDay] {
        TrainingPlanner.adjusted(TrainingPlanner.week(containing: .now, sessions: sessions),
                                 workouts: health.snapshot.workouts, marked: marked, today: .now)
    }

    var body: some View {
        NavigationStack(path: path) {
            Group {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView { content.padding(.horizontal, 20).padding(.vertical, 8) }
                            .frame(maxWidth: .infinity)
                        Divider().overlay(Color.linesoft)
                        if let day = selectedDay ?? todayOrNext {
                            workout(for: day)
                                .frame(maxWidth: .infinity)
                                .id(day.date)
                        }
                    }
                } else {
                    ScrollView { content.padding(.horizontal, 20).padding(.vertical, 8) }
                }
            }
            .background(Color.bg)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .progress:
                    ProgressScreen()
                case .day(let date):
                    if let day = week.first(where: { $0.date == date }) {
                        workout(for: day)
                            .navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
            .refreshable { await health.refresh() }
        }
        .task {
            if plans.isEmpty {
                context.insert(FitnessPlanRecord())
                try? context.save()
            }
            await health.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh() } }
        }
    }

    enum Route: Hashable {
        case day(Date)
        case progress
    }

    /// Built from scene storage, so it survives fold and unfold. Compact: the open day is pushed.
    /// Regular: it's shown beside the week instead, and stays chosen.
    private var path: Binding<[Route]> {
        Binding(
            get: {
                var routes: [Route] = []
                if sizeClass != .regular, openDay != 0 { routes.append(.day(Date(timeIntervalSince1970: openDay))) }
                if showingProgress { routes.append(.progress) }
                return routes
            },
            set: { routes in
                showingProgress = routes.contains(.progress)
                if sizeClass != .regular {
                    openDay = routes.compactMap { route -> Double? in
                        if case .day(let date) = route { return date.timeIntervalSince1970 }
                        return nil
                    }.last ?? 0
                }
            })
    }

    private var selectedDay: PlannedDay? {
        guard openDay != 0 else { return nil }
        return week.first { $0.date.timeIntervalSince1970 == openDay }
    }

    private var todayOrNext: PlannedDay? {
        let today = Calendar.current.startOfDay(for: .now)
        return week.first { $0.date >= today && !$0.kind.isRest } ?? week.first { $0.date >= today }
    }

    private func workout(for day: PlannedDay) -> some View {
        WorkoutView(day: day, week: weekNumber,
                    isDone: TrainingPlanner.isDone(day, workouts: health.snapshot.workouts, marked: marked),
                    isMarked: marked.contains(Calendar.current.startOfDay(for: day.date)),
                    setMarked: { setMarked($0, day: day) })
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            tiles
            VStack(spacing: 6) {
                ForEach(week) { day in row(day) }
            }
            Text("Missed a session? The plan moves it, but never stacks two hard days together. Workouts are recorded by your Apple Watch.")
                .font(.footnote)
                .foregroundStyle(.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This week's training")
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
            Spacer(minLength: 0)
            Button { showingProgress = true } label: {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.title3)
                    .foregroundStyle(.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Progress")
            Menu {
                Picker("Sessions a week", selection: Binding(get: { sessions }, set: setSessions)) {
                    ForEach(TrainingPlanner.sessionChoices, id: \.self) { Text("\($0) sessions a week").tag($0) }
                }
                Button("Start again from week 1", systemImage: "arrow.counterclockwise") { confirmingRestart = true }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .foregroundStyle(.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: .circle)
            }
            .accessibilityLabel("Plan settings")
            .confirmationDialog("Start the plan again from week 1?", isPresented: $confirmingRestart, titleVisibility: .visible) {
                Button("Start again") { setSessions(sessions, restart: true) }
            } message: {
                Text("Sets go back to the easier week 1 amounts. Workouts you've done stay in Apple Health.")
            }
        }
    }

    private var subtitle: String {
        let weekText = weekNumber <= TrainingPlanner.blockWeeks ? "Week \(weekNumber) of \(TrainingPlanner.blockWeeks)" : "Week \(weekNumber)"
        return "\(weekText) · \(sessions) sessions · built for your goal"
    }

    // MARK: Tiles

    private var tiles: some View {
        let calendar = TrainingPlanner.calendar
        let start = TrainingPlanner.weekStart(for: .now)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? .now
        let planned = week.filter { day in !day.kind.isRest && !week.contains { $0.movedFrom == day.date } }
        let done = planned.filter { TrainingPlanner.isDone($0, workouts: health.snapshot.workouts, marked: marked) }.count
        let active = health.snapshot.dailyActive.filter { $0.date >= start && $0.date < end }.map(\.value).reduce(0, +)
        let minutes = health.snapshot.workouts.filter { $0.start >= start && $0.start < end }.map(\.minutes).reduce(0, +)
        return HStack(spacing: 8) {
            tile("Done", "\(done) / \(planned.count)")
            tile("Active kcal", active > 0 ? Int(active.rounded()).formatted() : "–")
            tile("Exercise", minutes > 0 ? "\(minutes) min" : "–")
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

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.muted)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.surface, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    // MARK: Rows

    private func row(_ day: PlannedDay) -> some View {
        let state = DayState(day, week: week, workouts: health.snapshot.workouts, marked: marked)
        let isToday = Calendar.current.isDateInToday(day.date)
        let isOpen = sizeClass == .regular && (selectedDay ?? todayOrNext)?.date == day.date
        return Button {
            openDay = day.date.timeIntervalSince1970
        } label: {
            HStack(spacing: 12) {
                Text(day.date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_GB"))))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.ink)
                    .frame(width: 36, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(state.isMovedAway ? Color.muted : Color.ink)
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle).font(.caption).foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(state.tag)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(state.tagForeground)
                    .background(state.tagBackground, in: .rect(cornerRadius: 8))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .background(day.kind.isRest ? Color.clear : Color.surface, in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isOpen || isToday ? Color.accentline : (day.kind.isRest ? Color.linestrong : .clear),
                                  style: StrokeStyle(lineWidth: isOpen ? 2 : 1, dash: day.kind.isRest && !isToday && !isOpen ? [4, 4] : []))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(day.date.formatted(.dateTime.weekday(.wide))), \(state.title), \(state.subtitle), \(state.tag)")
        .accessibilityAddTraits(isToday ? .isSelected : [])
    }

    // MARK: Actions

    private func setSessions(_ value: Int) { setSessions(value, restart: false) }

    private func setSessions(_ value: Int, restart: Bool) {
        let start = restart ? Date.now : (record?.startDate ?? .now)
        context.insert(FitnessPlanRecord(startDate: start, sessionsPerWeek: value))
        try? context.save()
    }

    private func setMarked(_ on: Bool, day: PlannedDay) {
        let start = Calendar.current.startOfDay(for: day.date)
        if on {
            context.insert(SessionMark(day: start, kind: day.kind))
        } else {
            for mark in marks where mark.day == start { context.delete(mark) }
        }
        try? context.save()
    }
}

/// How a day's row reads. Neutral wording: a missed session is "not recorded", never failed.
struct DayState {
    var title: String
    var subtitle: String
    var tag: String
    var isMovedAway = false
    var tagForeground: Color = .ink2
    var tagBackground: Color = .seg

    init(_ day: PlannedDay, week: [PlannedDay], workouts: [WorkoutRecord], marked: Set<Date>) {
        let calendar = Calendar.current
        title = day.kind.title
        subtitle = day.kind.subtitle
        tag = day.kind.tag.rawValue
        if day.kind == .rest { subtitle = calendar.isDateInWeekend(day.date) ? "" : day.kind.subtitle }
        if day.kind.tag == .fitnessPlus {
            tagForeground = .info
            tagBackground = .infotint
        }
        if let from = day.movedFrom {
            subtitle = "Moved from \(from.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB")))) · \(day.kind.subtitle)"
        }
        if TrainingPlanner.isDone(day, workouts: workouts, marked: marked) {
            subtitle = "\(day.kind.minutes) min · done"
            tag = SessionTag.done.rawValue
            tagForeground = .accenttext
            tagBackground = .accenttint
            return
        }
        guard !day.kind.isRest, calendar.startOfDay(for: day.date) < calendar.startOfDay(for: .now) else { return }
        if let moved = week.first(where: { $0.movedFrom == day.date }) {
            subtitle = "Moved to \(moved.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB"))))"
            isMovedAway = true
        } else {
            subtitle = "Not recorded"
        }
    }
}

#Preview("Fitness · light") {
    FitnessView()
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Fitness · dark") {
    FitnessView()
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Fitness · no Health") {
    FitnessView()
        .environment(HealthModel.preview(HealthSnapshot()))
        .modelContainer(PrivateStore.preview(withTraining: false))
}
