import SwiftData
import SwiftUI

/// "Pick my exercises" (LARD-93, LARD-94): a session for each training day left this week and next,
/// keeping each day's type, for their goal and kit. Built from the exercise library at once with no
/// Claude call; "Ask Claude instead" gets Claude's picks. Nothing changes until "Use these".
struct TrainingPicksSheet: View {
    let dates: [Date]

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var saved: [SavedExercise]
    @State private var ideas: TrainingIdeas?
    @State private var fromClaude = false
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            WithTraining(dates: dates) { schedule in
                let days = TrainingPicks.days(in: schedule)
                List {
                    if days.isEmpty {
                        Text("There are no training days left to fill. Rest days stay as rest.")
                            .foregroundStyle(.muted)
                    }
                    if loading {
                        Label { Text("Claude is choosing exercises for \(days.count) days…") } icon: { ProgressView() }
                            .foregroundStyle(.muted)
                            .frame(minHeight: 44)
                    }
                    if let error {
                        Section {
                            Text(error).foregroundStyle(.dangertext)
                            Button("Try again") { load(schedule) }.frame(minHeight: 44)
                        }
                    }
                    if let ideas {
                        Section {
                            Text(fromClaude ? "Chosen by Claude for your goal and kit."
                                 : "From Stockfit's exercise library, for your goal and kit. No Claude call.")
                                .font(.dm(.footnote))
                                .foregroundStyle(.muted)
                            if !fromClaude, !loading {
                                Button("Ask Claude instead", systemImage: "sparkles") { load(schedule) }
                                    .frame(minHeight: 44)
                            }
                        }
                        if let note = ideas.note {
                            Section { Label(note, systemImage: "sparkles").font(.dm(.subheadline)).foregroundStyle(.ink2) }
                        }
                        ForEach(days, id: \.date) { day in
                            if let session = ideas.sessions(on: day.date).first {
                                Section(day.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)
                                    .locale(Locale(identifier: "en_GB")))) {
                                    CustomSessionSummary(session: session)
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.bg)
                .safeAreaInset(edge: .bottom) {
                    if let ideas {
                        Button { use(ideas) } label: {
                            Text("Use these")
                                .font(.dm(.body).weight(.semibold))
                                .foregroundStyle(Color.onaccent)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.pressable)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(Color.bg)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .accessibilityHint("Puts these sessions on their days. You can still swap any day.")
                    }
                }
                .task { if ideas == nil, !loading, !days.isEmpty { ideas = TrainingPicks.fromLibrary(schedule, library: library) } }
            }
            .navigationTitle("Your exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var library: [LibraryExercise] { ExerciseLibrary.bundled + saved.compactMap(\.exercise) }

    private func load(_ schedule: TrainingSchedule) {
        guard let request = TrainingPicks.request(schedule) else { return }
        loading = true
        error = nil
        Task {
            do throws(TrainingIdeasError) {
                ideas = try await TrainingIdeasServices.make().sessions(for: request)
                fromClaude = true
            } catch {
                self.error = error.message
            }
            loading = false
        }
    }

    private func use(_ ideas: TrainingIdeas) {
        if fromClaude { TrainingRecords.keepExercises(from: ideas.sessions.map(\.session), library: library, context: context) }
        let items = ideas.sessions.map { (day: $0.date, kind: Optional($0.session.type.session), custom: Optional($0.session)) }
        withLarderAnimation { TrainingRecords.setChanges(items, context: context) }
        Feedback.play(.success)
        dismiss()
    }
}

/// Which days "Pick my exercises" fills. Pure, so it's tested.
enum TrainingPicks {
    /// Training days from today on that aren't done yet.
    static func days(in schedule: TrainingSchedule, now: Date = .now,
                     calendar: Calendar = TrainingPlanner.calendar) -> [PlannedDay] {
        let today = calendar.startOfDay(for: now)
        return schedule.days.filter { !$0.kind.isRest && $0.date >= today && !schedule.isDone($0) }
    }

    /// The same days filled from the library, on the phone. Days the library can't fill keep their
    /// session (rare: only with no kit for a type).
    static func fromLibrary(_ schedule: TrainingSchedule, library: [LibraryExercise] = ExerciseLibrary.bundled,
                            now: Date = .now) -> TrainingIdeas {
        let preferences = schedule.setup.preferences
        let kit = ExerciseLibrary.kit(from: preferences.kit)
        let focus = ExerciseLibrary.focus(from: preferences.goal)
        let week = schedule.weekNumber(on: now)
        var sessions: [(date: Date, session: CustomSession)] = []
        for (index, day) in days(in: schedule, now: now).enumerated() {
            guard let type = CustomSession.Kind(day.kind),
                  let session = ExerciseLibrary.session(type, focus: focus, kit: kit, week: week, seed: index, library: library)
            else { continue }
            sessions.append((TrainingPlanner.calendar.startOfDay(for: day.date), session))
        }
        return TrainingIdeas(note: ExerciseLibrary.spotNote(goal: preferences.goal), sessions: sessions)
    }

    static func request(_ schedule: TrainingSchedule, now: Date = .now) -> TrainingRequest? {
        let days = days(in: schedule, now: now)
        guard !days.isEmpty else { return nil }
        let preferences = schedule.setup.preferences
        return TrainingRequest(days: days.map { .init(date: $0.date, type: CustomSession.Kind($0.kind)) },
                               optionsPerDay: 1, goal: preferences.goal, kit: preferences.kit,
                               week: schedule.weekNumber(on: now))
    }
}
