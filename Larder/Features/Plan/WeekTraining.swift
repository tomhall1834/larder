import SwiftData
import SwiftUI

/// The training plan laid over any run of days (LARD-90), so the Week tab can show each day's
/// session under its meals even when the seven days cross a Monday. Pure, so it's tested.
struct TrainingSchedule: Equatable {
    var days: [PlannedDay]
    var workouts: [WorkoutRecord]
    var marked: Set<Date>
    var setup: TrainingSetup
    var planStart: Date

    init(dates: [Date], setup: TrainingSetup, planStart: Date, workouts: [WorkoutRecord], marked: Set<Date>,
         today: Date = .now, calendar: Calendar = TrainingPlanner.calendar) {
        self.workouts = workouts
        self.marked = marked
        self.setup = setup
        self.planStart = planStart
        var starts: [Date] = []
        for date in dates {
            let start = TrainingPlanner.weekStart(for: date, calendar: calendar)
            if !starts.contains(start) { starts.append(start) }
        }
        days = starts.flatMap { start in
            setup.adjustedWeek(containing: start, workouts: workouts, marked: marked, today: today, calendar: calendar)
        }
    }

    func day(on date: Date, calendar: Calendar = TrainingPlanner.calendar) -> PlannedDay? {
        days.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    func isDone(_ day: PlannedDay) -> Bool {
        TrainingPlanner.isDone(day, workouts: workouts, marked: marked)
    }

    func isMarked(_ day: PlannedDay) -> Bool {
        marked.contains(TrainingPlanner.calendar.startOfDay(for: day.date))
    }

    func state(for day: PlannedDay) -> DayState {
        DayState(day, week: days, workouts: workouts, marked: marked)
    }

    func weekNumber(on date: Date) -> Int {
        TrainingPlanner.weekNumber(planStart: planStart, on: date)
    }
}

/// Reads the private training records and Apple Health workouts, and hands the schedule for the
/// given days to its content. Training stays private to this phone (CLAUDE.md).
struct WithTraining<Content: View>: View {
    let dates: [Date]
    @ViewBuilder var content: (TrainingSchedule) -> Content

    @Environment(HealthModel.self) private var health
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var marks: [SessionMark]
    @Query private var changes: [SessionChange]

    var body: some View {
        content(TrainingSchedule(dates: dates,
                                 setup: TrainingSetup(plans: plans, changes: changes),
                                 planStart: plans.first?.startDate ?? .now,
                                 workouts: health.snapshot.workouts,
                                 marked: Set(marks.map(\.day))))
    }
}

/// Changes to the private training records.
@MainActor
enum TrainingRecords {
    static func setSessions(_ value: Int, restart: Bool, current: FitnessPlanRecord?, context: ModelContext) {
        var preferences = current?.preferences ?? .standard
        preferences.sessions = value
        setPreferences(preferences, restart: restart, current: current, context: context)
    }

    /// Saves new preferences as the newest plan record. Week numbers carry on unless restarting.
    static func setPreferences(_ preferences: TrainingPreferences, restart: Bool, current: FitnessPlanRecord?,
                               context: ModelContext) {
        let start = restart ? Date.now : (current?.startDate ?? .now)
        context.insert(FitnessPlanRecord(startDate: start, preferences: preferences))
        try? context.save()
    }

    /// Rebuilds the plan from the preferences (LARD-92): saves them, and days changed by hand from
    /// today on go back to the plan. Past days, and what was done, are left alone.
    static func rebuild(_ preferences: TrainingPreferences, current: FitnessPlanRecord?, context: ModelContext,
                        now: Date = .now) {
        let today = TrainingPlanner.calendar.startOfDay(for: now)
        let changes = (try? context.fetch(FetchDescriptor<SessionChange>())) ?? []
        for change in changes where change.day >= today { context.delete(change) }
        setPreferences(preferences, restart: false, current: current, context: context)
    }

    /// Sets one day's session, or puts it back to the plan when `kind` is nil.
    static func setChange(_ kind: SessionKind?, on day: Date, context: ModelContext) {
        setChanges([(day, kind, nil)], context: context)
    }

    /// Keeps the exercises from a Claude session that the library doesn't have (LARD-94), so they can
    /// be found by name next time without asking Claude.
    static func keepExercises(from sessions: [CustomSession], library: [LibraryExercise], context: ModelContext) {
        var known = library
        for session in sessions {
            let new = ExerciseLibrary.newExercises(in: session, library: known)
            for exercise in new { context.insert(SavedExercise(exercise)) }
            known += new
        }
        try? context.save()
    }

    /// Puts a session Claude wrote on a day (LARD-93).
    static func setCustom(_ custom: CustomSession, on day: Date, context: ModelContext) {
        setChanges([(day, custom.type.session, custom)], context: context)
    }

    /// Several days at once, saved together.
    static func setChanges(_ items: [(day: Date, kind: SessionKind?, custom: CustomSession?)], context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<SessionChange>())) ?? []
        for item in items {
            let start = TrainingPlanner.calendar.startOfDay(for: item.day)
            for change in existing where change.day == start { context.delete(change) }
            if let kind = item.kind { context.insert(SessionChange(day: start, kind: kind, custom: item.custom)) }
        }
        try? context.save()
    }

    static func setMarked(_ on: Bool, day: PlannedDay, context: ModelContext) {
        let start = TrainingPlanner.calendar.startOfDay(for: day.date)
        if on {
            context.insert(SessionMark(day: start, kind: day.kind))
        } else {
            let marks = (try? context.fetch(FetchDescriptor<SessionMark>())) ?? []
            for mark in marks where mark.day == start { context.delete(mark) }
        }
        try? context.save()
    }

    /// Another session on a day (LARD-101), or a change to one already added.
    static func saveExtra(_ kind: SessionKind, custom: CustomSession?, on day: Date, replacing extra: ExtraSession?,
                          context: ModelContext) {
        if let extra {
            extra.kindRaw = kind.rawValue
            extra.customJSON = custom?.json ?? ""
            extra.doneAt = nil
        } else {
            context.insert(ExtraSession(day: day, kind: kind, custom: custom))
        }
        try? context.save()
    }

    static func removeExtra(_ extra: ExtraSession, context: ModelContext) {
        context.delete(extra)
        try? context.save()
    }

    static func setExtraDone(_ done: Bool, extra: ExtraSession, context: ModelContext) {
        extra.doneAt = done ? .now : nil
        try? context.save()
    }

    /// Makes the first plan record, so week 1 starts now.
    static func ensurePlan(context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<FitnessPlanRecord>())) ?? 0
        guard count == 0 else { return }
        context.insert(FitnessPlanRecord())
        try? context.save()
    }
}

/// One day's session, opened from the Today, Week or Fitness tab. Today and later can be changed.
struct TrainingDayScreen: View {
    let date: Date

    @Environment(\.modelContext) private var context
    @State private var changing = false

    var body: some View {
        WithTraining(dates: [date]) { schedule in
            if let day = schedule.day(on: date) {
                WorkoutView(day: day, week: schedule.weekNumber(on: day.date),
                            isDone: schedule.isDone(day), isMarked: schedule.isMarked(day),
                            setMarked: { TrainingRecords.setMarked($0, day: day, context: context) })
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if SessionChoice.canChange(day.date) {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Change") { changing = true }
                                    .accessibilityLabel("Change this day's session")
                            }
                        }
                    }
                    .sheet(isPresented: $changing) { SessionPickerSheet(date: day.date) }
            }
        }
    }
}

/// Picking a day's session by hand (LARD-92). Pure parts, so they're tested.
enum SessionChoice {
    /// Only today and later: past days are a record of what happened.
    static func canChange(_ date: Date, now: Date = .now, calendar: Calendar = TrainingPlanner.calendar) -> Bool {
        calendar.startOfDay(for: date) >= calendar.startOfDay(for: now)
    }

    /// Whether putting `kind` on the day puts two hard days together.
    static func isBackToBack(_ kind: SessionKind, before: SessionKind?, after: SessionKind?) -> Bool {
        kind.isHard && (before?.isHard == true || after?.isHard == true)
    }
}

/// Choose a day's session (LARD-92), or ask Claude for one (LARD-93): type what you fancy, an exercise
/// or a class by name, and pick from three. The person can put hard days together if they want; the
/// sheet just says so.
struct SessionPickerSheet: View {
    let date: Date
    /// Adding another session to the day (LARD-101), or changing one already added.
    var adding = false
    var extra: ExtraSession? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var saved: [SavedExercise]
    @State private var ask = ""
    @State private var asked: String?
    @State private var ideas: TrainingIdeas?
    @State private var loading = false
    @State private var error: String?
    @FocusState private var typing: Bool

    private var calendar: Calendar { TrainingPlanner.calendar }
    private var dates: [Date] {
        [-1, 0, 1].compactMap { calendar.date(byAdding: .day, value: $0, to: calendar.startOfDay(for: date)) }
    }

    var body: some View {
        NavigationStack {
            WithTraining(dates: dates) { schedule in
                let main = schedule.day(on: date, calendar: calendar)
                // An added session can be any type, whatever the plan has that day.
                let day = isExtra ? nil : main
                let before = schedule.day(on: dates[0], calendar: calendar)?.kind
                let after = schedule.day(on: dates[2], calendar: calendar)?.kind
                List {
                    Section {
                        askBox(schedule: schedule, before: before, after: after)
                    } footer: {
                        Text(askFooter(schedule.setup.preferences))
                    }
                    librarySection(day: day, schedule: schedule, before: before, after: after)
                    claudeSection(before: before, after: after)
                    Section("Or pick one") {
                        ForEach(SessionKind.allCases.filter { !isExtra || !$0.isRest }) { kind in
                            standardRow(kind, current: day, before: before, after: after)
                        }
                    }
                    if let extra {
                        Section {
                            Button("Remove this session", systemImage: "trash", role: .destructive) {
                                withLarderAnimation { TrainingRecords.removeExtra(extra, context: context) }
                                dismiss()
                            }
                            .frame(minHeight: 44)
                        }
                    }
                    if day?.isChanged == true {
                        Section {
                            Button("Back to the plan", systemImage: "arrow.uturn.backward") { choose(nil) }
                                .foregroundStyle(.accenttext)
                                .frame(minHeight: 44)
                        } footer: {
                            Text("Only this day changes. Rebuild your plan on the Fitness tab to change every week.")
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.bg)
            }
            .navigationTitle((adding ? "Add to " : "") + date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB"))))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func askFooter(_ preferences: TrainingPreferences) -> String {
        var text = "Search Larder's exercise library, like “kettlebell” or “core”, or tap Ask Claude for anything else, like a class at David Lloyd or a workout from another app."
        let goal = preferences.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        if !goal.isEmpty { text += " Claude also knows your goal: \(goal)." }
        return text
    }

    private func askBox(schedule: TrainingSchedule, before: SessionKind?, after: SessionKind?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "text.bubble").foregroundStyle(.muted).accessibilityHidden(true)
            TextField("What do you fancy?", text: $ask, prompt: Text("Search or ask, e.g. kettlebell, core"), axis: .vertical)
                .lineLimit(1...3)
                .focused($typing)
                .submitLabel(.go)
                .onSubmit { send(schedule: schedule, before: before, after: after) }
                .foregroundStyle(.ink)
            if !ask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Ask Claude") { send(schedule: schedule, before: before, after: after) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .buttonStyle(.borderless)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(loading)
            }
        }
    }

    private var library: [LibraryExercise] { ExerciseLibrary.bundled + saved.compactMap(\.exercise) }
    private var isExtra: Bool { adding || extra != nil }

    /// Sessions built on the phone from the library (LARD-94): instant, and no Claude call.
    @ViewBuilder
    private func librarySection(day: PlannedDay?, schedule: TrainingSchedule, before: SessionKind?, after: SessionKind?) -> some View {
        let options = ExerciseLibrary.options(for: ask, dayType: day.flatMap { CustomSession.Kind($0.kind) },
                                              preferences: schedule.setup.preferences,
                                              week: schedule.weekNumber(on: date), library: library)
        Section {
            if let note = ExerciseLibrary.spotNote(goal: ask.isEmpty ? schedule.setup.preferences.goal : ask) {
                Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(.ink2)
            }
            ForEach(Array(options.enumerated()), id: \.offset) { _, session in
                Button { pick(session, fromClaude: false) } label: {
                    CustomSessionSummary(session: session,
                                         warning: SessionChoice.isBackToBack(session.type.session, before: before, after: after)
                                             ? "Next to another hard day. Fine if you feel up to it." : nil)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts this session on the day")
            }
            if options.isEmpty {
                Text("Nothing in the library for that. Tap Ask Claude.")
                    .font(.subheadline)
                    .foregroundStyle(.muted)
            }
        } header: {
            Text(ask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "From your library" : "From your library: “\(ask.trimmingCharacters(in: .whitespacesAndNewlines))”")
        }
    }

    @ViewBuilder
    private func claudeSection(before: SessionKind?, after: SessionKind?) -> some View {
        if loading || ideas != nil || error != nil {
            Section {
                if loading {
                    Label { Text("Asking Claude…") } icon: { ProgressView() }
                        .foregroundStyle(.muted)
                        .frame(minHeight: 44)
                }
                if let note = ideas?.note {
                    Label(note, systemImage: "sparkles").font(.footnote).foregroundStyle(.ink2)
                }
                ForEach(Array((ideas?.sessions(on: date) ?? []).enumerated()), id: \.offset) { _, session in
                    Button { pick(session, fromClaude: true) } label: {
                        CustomSessionSummary(session: session,
                                             warning: SessionChoice.isBackToBack(session.type.session, before: before, after: after)
                                                 ? "Next to another hard day. Fine if you feel up to it." : nil)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Puts this session on the day")
                }
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(.dangertext)
                }
            } header: {
                if let asked { Text("From Claude: “\(asked)”") }
            }
        }
    }

    private func standardRow(_ kind: SessionKind, current: PlannedDay?, before: SessionKind?, after: SessionKind?) -> some View {
        Button { choose(kind) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.body.weight(.medium)).foregroundStyle(.ink)
                    Text(kind.subtitle).font(.caption).foregroundStyle(.muted)
                    if SessionChoice.isBackToBack(kind, before: before, after: after) {
                        Text("Next to another hard day. Fine if you feel up to it.")
                            .font(.caption)
                            .foregroundStyle(Color.warntext)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if current?.kind == kind, current?.custom == nil {
                    Image(systemName: "checkmark").foregroundStyle(.accenttext).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current?.kind == kind && current?.custom == nil ? .isSelected : [])
    }

    private func send(schedule: TrainingSchedule, before: SessionKind?, after: SessionKind?) {
        let text = ask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !loading else { return }
        typing = false
        let preferences = schedule.setup.preferences
        let request = TrainingRequest(days: [.init(date: date, type: nil, before: before, after: after)], optionsPerDay: 3,
                                      ask: text, goal: preferences.goal, kit: preferences.kit,
                                      week: schedule.weekNumber(on: date))
        asked = text
        loading = true
        error = nil
        ideas = nil
        Task {
            do throws(TrainingIdeasError) {
                ideas = try await TrainingIdeasServices.make().sessions(for: request)
            } catch {
                self.error = error.message
            }
            loading = false
        }
    }

    private func pick(_ session: CustomSession, fromClaude: Bool) {
        if fromClaude { TrainingRecords.keepExercises(from: [session], library: library, context: context) }
        withLarderAnimation {
            if isExtra {
                TrainingRecords.saveExtra(session.type.session, custom: session, on: date, replacing: extra, context: context)
            } else {
                TrainingRecords.setCustom(session, on: date, context: context)
            }
        }
        Feedback.play(.success)
        dismiss()
    }

    private func choose(_ kind: SessionKind?) {
        withLarderAnimation {
            if isExtra, let kind {
                TrainingRecords.saveExtra(kind, custom: nil, on: date, replacing: extra, context: context)
            } else {
                TrainingRecords.setChange(kind, on: date, context: context)
            }
        }
        Feedback.play(.success)
        dismiss()
    }
}

/// A session Claude wrote, as a row: title, time and focus, and the exercises in one line.
struct CustomSessionSummary: View {
    let session: CustomSession
    var warning: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(session.title).font(.headline).foregroundStyle(.ink)
            Text("\(session.minutes) min · \(session.focus)").font(.caption).foregroundStyle(.muted)
            Text(session.exercises.map(\.name).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let warning {
                Text(warning).font(.caption).foregroundStyle(Color.warntext)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }
}

/// The exercise line on a day: the session, how it's going, and its tag. Rest days are quieter.
struct ExerciseRow: View {
    let day: PlannedDay
    let state: DayState
    /// Shown above the session; nil where every row is exercise (the Fitness tab).
    var label: String? = "EXERCISE"
    /// Set for a session added to the day (LARD-101): changing it changes only that one.
    var extra: ExtraSession? = nil
    var open: () -> Void

    @State private var changing = false
    @State private var adding = false

    private var symbol: String {
        switch day.kind {
        case .strengthA, .strengthB: "figure.strengthtraining.traditional"
        case .walk: "figure.walk"
        case .hiit: "figure.highintensity.intervaltraining"
        case .longCardio: "figure.outdoor.cycle"
        case .rest: "bed.double"
        }
    }

    private var canChange: Bool { SessionChoice.canChange(day.date) }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) { rowContent }
                .buttonStyle(.plain)
            // A visible way to change the day, like the swap button on meals (LARD-92).
            if canChange {
                Button { changing = true } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                // Lines up with the meal rows' swap buttons, which sit 6 points further in.
                .padding(.trailing, 6)
            }
        }
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 12))
        .contextMenu {
            if canChange {
                Button("Change session…", systemImage: "arrow.triangle.2.circlepath") { changing = true }
                Button("Add another session…", systemImage: "plus") { adding = true }
            }
        }
        .sheet(isPresented: $changing) { SessionPickerSheet(date: day.date, extra: extra) }
        .sheet(isPresented: $adding) { SessionPickerSheet(date: day.date, adding: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(["Exercise", state.title, state.subtitle, day.kind.isRest ? "" : state.tag]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint(day.kind.isRest ? "Opens the day" : "Opens the workout")
        .accessibilityAction { open() }
        .accessibilityAction(named: "Change session") { if canChange { changing = true } }
        .accessibilityAction(named: "Add another session") { if canChange { adding = true } }
    }

    private var rowContent: some View {
            AdaptiveStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.subheadline)
                    .foregroundStyle(day.kind.isRest ? Color.muted : Color.info)
                    .frame(width: 36, height: 36)
                    .background(day.kind.isRest ? Color.bg : Color.infotint, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let label {
                        Text(label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.muted)
                    }
                    Text(state.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(state.isMovedAway || day.kind.isRest ? Color.muted : Color.ink)
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle).font(.caption).foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !day.kind.isRest {
                    Text(state.tag)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(state.tagForeground)
                        .background(state.tagBackground, in: .rect(cornerRadius: 8))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .contentShape(.rect)
    }
}

/// How a day's session reads. Neutral wording: a missed session is "not recorded", never failed.
struct DayState {
    var title: String
    var subtitle: String
    var tag: String
    var isMovedAway = false
    var tagForeground: Color = .ink2
    var tagBackground: Color = .seg

    init(_ day: PlannedDay, week: [PlannedDay], workouts: [WorkoutRecord], marked: Set<Date>) {
        let calendar = Calendar.current
        title = day.title
        subtitle = day.subtitle
        tag = day.tag.rawValue
        if day.kind == .rest { subtitle = calendar.isDateInWeekend(day.date) ? "" : day.kind.subtitle }
        if day.tag == .fitnessPlus {
            tagForeground = .info
            tagBackground = .infotint
        }
        if day.isChanged, !day.kind.isRest, day.custom == nil { subtitle = "\(day.kind.subtitle) · your change" }
        if let from = day.movedFrom {
            subtitle = "Moved from \(from.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_GB")))) · \(day.subtitle)"
        }
        if TrainingPlanner.isDone(day, workouts: workouts, marked: marked) {
            subtitle = "\(day.minutes) min · done"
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
