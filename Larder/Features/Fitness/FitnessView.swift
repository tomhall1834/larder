import SwiftData
import SwiftUI

/// The Fitness tab (LARD-92): this week's and next week's sessions, and the plan's settings — sessions a
/// week, the days you can train, HIIT on or off — with a button to rebuild the plan from them. Any
/// day from today on can be changed by hand (also from Today and Week). Unfolded, the settings sit
/// beside the weeks. Training stays private to this phone (CLAUDE.md).
struct FitnessView: View {
    @Environment(HealthModel.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \FitnessPlanRecord.createdAt, order: .reverse) private var plans: [FitnessPlanRecord]
    @Query private var changes: [SessionChange]
    /// Progress, pushed with a value-based link (LARD-102), like the days.
    @State private var showingProgress: ProgressRoute?
    @State private var openDate: Date?
    /// Settings being edited; nil until changed, so it always starts from what's saved.
    @State private var draft: TrainingPreferences?
    @State private var confirmingRebuild = false
    @State private var confirmingRestart = false
    @State private var rebuilt = false
    /// The goal and kit as typed (LARD-93); saved when they ask Claude.
    @State private var goalText: String?
    @State private var kitText: String?
    @State private var picking = false
    @FocusState private var typingGoal: Bool

    private var record: FitnessPlanRecord? { plans.first }
    private var saved: TrainingPreferences { record?.preferences ?? .standard }
    private var editing: TrainingPreferences { draft ?? saved }
    private var calendar: Calendar { TrainingPlanner.calendar }
    private var thisWeek: [Date] { days(from: TrainingPlanner.weekStart(for: .now)) }
    private var nextWeek: [Date] {
        days(from: calendar.date(byAdding: .day, value: 7, to: TrainingPlanner.weekStart(for: .now)) ?? .now)
    }
    private var changesAhead: Int {
        let today = calendar.startOfDay(for: .now)
        return Set(changes.filter { $0.day >= today }.map(\.day)).count
    }
    private var canRebuild: Bool { editing.shape != saved.shape || changesAhead > 0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    progressCard
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 14) { weeks }
                            VStack(alignment: .leading, spacing: 14) { goalCard; settings }
                        }
                    } else {
                        goalCard
                        weeks
                        settings
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .clearOfTabBars()
            .background(Color.bg)
            .scrollDismissesKeyboard(.interactively)
            .titleBand("Fitness", subtitle: "Week \(TrainingPlanner.weekNumber(planStart: record?.startDate ?? .now, on: .now)) · \(saved.sessions) sessions a week")
            .toolbar(.hidden, for: .navigationBar)
            .onQuickAction([.startSession, .rebuild]) { action in
                if action == .startSession {
                    openDate = calendar.startOfDay(for: .now)
                    LiveActivityCenter.shared.workoutStarted()
                } else {
                    confirmingRebuild = true
                }
            }
            .refreshable { await health.refresh() }
            .navigationDestination(item: $openDate) { TrainingDayScreen(date: $0) }
            .navigationDestination(item: $showingProgress) { _ in ProgressScreen() }
            .sheet(isPresented: $picking) { TrainingPicksSheet(dates: thisWeek + nextWeek) }
        }
        .task { await health.refresh() }
    }

    private func days(from start: Date) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    // MARK: Progress

    /// Progress opens from here (LARD-135): weight as a weekly average, never daily swings.
    private var progressCard: some View {
        Button { showingProgress = ProgressRoute() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PROGRESS")
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.muted)
                    if let kg = health.snapshot.averageWeightKg {
                        Text("\(kg.formatted(.number.precision(.fractionLength(1)))) kg")
                            .font(.serif(.title))
                            .foregroundStyle(.ink)
                        Text("This week's average")
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    } else {
                        Text("Weight, workouts and your target")
                            .font(.dm(.subheadline).weight(.medium))
                            .foregroundStyle(.ink)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Label("Progress", systemImage: "chart.line.uptrend.xyaxis")
                    .font(.dm(.subheadline).weight(.bold))
                    .foregroundStyle(.accenttext)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
                    .overlay(RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.linestrong, lineWidth: StyleC.border))
            }
            .styleCCard()
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Progress")
    }

    // MARK: Weeks

    private var weeks: some View {
        WithTraining(dates: thisWeek + nextWeek) { schedule in
            VStack(alignment: .leading, spacing: 14) {
                weekCard("THIS WEEK", dates: thisWeek, schedule: schedule)
                weekCard("NEXT WEEK", dates: nextWeek, schedule: schedule)
                Text("Tap the swap button on a day to change its session. Only that day changes.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
        }
    }

    private func weekCard(_ title: String, dates: [Date], schedule: TrainingSchedule) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(title) · \(WeekPlan.rangeText(dates))")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(spacing: 0) {
                ForEach(Array(dates.enumerated()), id: \.element) { index, date in
                    if let day = schedule.day(on: date, calendar: calendar) {
                        HStack(spacing: 8) {
                            dayLabel(date)
                            ExerciseRow(day: day, state: schedule.state(for: day), label: nil) { openDate = day.date }
                        }
                        DayExtras(date: date, main: day, showsAdd: false)
                            .padding(.leading, 48)
                        if index < dates.count - 1 { Divider().overlay(Color.linesoft) }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .styleCCard(padding: 0)
        }
    }

    private func dayLabel(_ date: Date) -> some View {
        let isToday = calendar.isDateInToday(date)
        return VStack(spacing: 0) {
            Text(date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_GB"))))
                .font(.dm(.caption2).weight(.semibold))
            Text(date.formatted(.dateTime.day()))
                .font(.dm(.subheadline).weight(.semibold))
        }
        .foregroundStyle(isToday ? Color.accenttext : Color.muted)
        .frame(minWidth: 34)
        .accessibilityHidden(true)
    }

    // MARK: Goal (LARD-93)

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR GOAL AND PLAN")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 12) {
                TextField("What do you want to work on?", text: Binding(get: { goalText ?? saved.goal }, set: { goalText = $0 }),
                          prompt: Text("e.g. burn belly fat, stronger legs for skiing"), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($typingGoal)
                    .foregroundStyle(.ink)
                    .accessibilityLabel("Your goal")
                Divider().overlay(Color.linesoft)
                TextField("What can you use?", text: Binding(get: { kitText ?? saved.kit }, set: { kitText = $0 }),
                          prompt: Text("e.g. dumbbells at home, David Lloyd gym"), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($typingGoal)
                    .foregroundStyle(.ink)
                    .accessibilityLabel("Equipment and places you can use")
                Button { pickExercises() } label: {
                    Label("Pick my exercises", systemImage: "sparkles")
                        .font(.dm(.body).weight(.semibold))
                        .foregroundStyle(Color.onaccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.hero, in: .rect(cornerRadius: StyleC.radius))
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Chooses exercises for your training days this week and next, for you to check first")
                Text("Picks come from Stockfit's exercise library first, with Claude if you want more. Each day keeps its type, so hard days stay apart. To change one day, use its swap button.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .padding(14)
            .styleCCard(padding: 0)
        }
    }

    /// Saves the goal and kit (only if changed), then opens the picks.
    private func pickExercises() {
        typingGoal = false
        var next = saved
        next.goal = (goalText ?? saved.goal).trimmingCharacters(in: .whitespacesAndNewlines)
        next.kit = (kitText ?? saved.kit).trimmingCharacters(in: .whitespacesAndNewlines)
        if next != saved { TrainingRecords.setPreferences(next, restart: false, current: record, context: context) }
        goalText = nil
        kitText = nil
        picking = true
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("YOUR PLAN")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sessions a week").font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                    Picker("Sessions a week", selection: binding(\.sessions)) {
                        ForEach(TrainingPlanner.sessionChoices, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Days you can train").font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                    dayChips
                }
                Toggle(isOn: binding(\.includesHIIT)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HIIT with Fitness+").font(.dm(.subheadline).weight(.medium)).foregroundStyle(.ink)
                        Text("Off swaps it for a brisk walk.").font(.dm(.caption)).foregroundStyle(.muted)
                    }
                }
                .tint(.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("YOUR WEEK").font(.dm(.caption2).weight(.semibold)).foregroundStyle(.muted)
                    Text(FitnessText.weekLine(TrainingPlanner.template(editing)))
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                rebuildButton
            }
            .padding(14)
            .styleCCard(padding: 0)
            Button("Start again from week 1", systemImage: "arrow.counterclockwise") { confirmingRestart = true }
                .font(.dm(.subheadline))
                .foregroundStyle(.accenttext)
                .frame(minHeight: 44)
                .confirmationDialog("Start the training plan again from week 1?", isPresented: $confirmingRestart,
                                    titleVisibility: .visible) {
                    Button("Start again") {
                        TrainingRecords.setPreferences(saved, restart: true, current: record, context: context)
                    }
                } message: {
                    Text("Sets go back to the easier week 1 amounts. Workouts you've done stay in Apple Health.")
                }
        }
    }

    private var dayChips: some View {
        let letters = ["M", "T", "W", "T", "F", "S", "S"]
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { index in
                let on = editing.days.contains(index)
                Button {
                    var next = editing
                    if on { next.days.remove(index) } else { next.days.insert(index) }
                    // At least one day, or there's no plan.
                    if !next.days.isEmpty { draft = next }
                } label: {
                    Text(letters[index])
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(on ? Color.onaccent : Color.ink2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Color.accent : Color.seg, in: .rect(cornerRadius: StyleC.radius))
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(names[index])
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityHint(on ? "Can train. Tap to rest that day" : "Rest day. Tap to train that day")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var rebuildButton: some View {
        Button { confirmingRebuild = true } label: {
            Label(rebuilt && !canRebuild ? "Plan rebuilt" : "Rebuild my plan",
                  systemImage: rebuilt && !canRebuild ? "checkmark" : "arrow.triangle.2.circlepath")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(canRebuild ? Color.onaccent : Color.muted)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(canRebuild ? Color.accent : Color.seg, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(!canRebuild)
        .accessibilityHint("Builds your sessions from these settings, from today on")
        .confirmationDialog("Rebuild your plan from today?", isPresented: $confirmingRebuild, titleVisibility: .visible) {
            Button("Rebuild") { rebuild() }
        } message: {
            Text(FitnessText.rebuildMessage(changesAhead: changesAhead))
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<TrainingPreferences, Value>) -> Binding<Value> {
        Binding(get: { editing[keyPath: path] }, set: { value in
            var next = editing
            next[keyPath: path] = value
            draft = next
        })
    }

    private func rebuild() {
        var next = editing
        next.goal = saved.goal
        next.kit = saved.kit
        withLarderAnimation { TrainingRecords.rebuild(next, current: record, context: context) }
        draft = nil
        rebuilt = true
        Feedback.play(.success)
    }
}

/// Wording for the Fitness tab. Pure, so it's tested.
enum FitnessText {
    /// "Mon Strength A · Tue Brisk walk · …", training days only.
    static func weekLine(_ kinds: [SessionKind]) -> String {
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let line = zip(names, kinds).filter { !$1.isRest }.map { "\($0) \($1.shortTitle)" }.joined(separator: " · ")
        return line.isEmpty ? "Rest all week" : line
    }

    static func rebuildMessage(changesAhead: Int) -> String {
        var text = "Your sessions from today on follow these settings. Past days and anything you've done stay as they are."
        if changesAhead > 0 {
            text += " \(changesAhead) day\(changesAhead == 1 ? "" : "s") you changed will go back to the plan."
        }
        return text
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

/// The Progress screen as a navigation value.
struct ProgressRoute: Hashable, Identifiable {
    var id: Int { 0 }
}
