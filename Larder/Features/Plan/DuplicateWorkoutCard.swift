import SwiftData
import SwiftUI

/// "You had a planned run today. Replace it with this run?" (LARD-111), for each Health workout
/// that looks like an open planned session. Replace ticks the planned session off with the
/// workout's own time and calories; Keep both shows the workout separately; Not now asks again later.
struct DuplicateWorkoutCards: View {
    let suggestions: [DuplicateSuggestion]

    @Environment(\.modelContext) private var context
    @AppStorage(WorkoutDecisions.defaultsKey) private var stored = Data()
    @State private var later: Set<String> = []

    var body: some View {
        ForEach(suggestions.filter { !later.contains(WorkoutMatch.key($0.workout)) }, id: \.workout.start) { suggestion in
            card(suggestion)
        }
    }

    private func card(_ suggestion: DuplicateSuggestion) -> some View {
        let workout = suggestion.workout
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: workout.activity.symbol)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.accenttext)
                    .frame(width: 36, height: 36)
                    .background(Color.accenttint, in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(DuplicateText.title(suggestion))
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.ink)
                    Text(DuplicateText.detail(workout))
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(suggestion) }
                VStack(alignment: .leading, spacing: 4) { buttons(suggestion) }
            }
        }
        .padding(12)
        .background(Color.accenttint.opacity(0.5), in: .rect(cornerRadius: StyleC.radius))
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func buttons(_ suggestion: DuplicateSuggestion) -> some View {
        Button("Replace") { replace(suggestion) }
            .buttonStyle(.styleCFilled)
        Button("Keep both") { keep(suggestion) }
            .buttonStyle(.styleCOutline)
        Button("Not now") { later.insert(WorkoutMatch.key(suggestion.workout)) }
            .buttonStyle(.pressable(tinted: true))
    }

    private var decisions: WorkoutDecisions {
        (try? JSONDecoder().decode(WorkoutDecisions.self, from: stored)) ?? .init()
    }

    private func store(_ decisions: WorkoutDecisions) {
        if let data = try? JSONEncoder().encode(decisions) { stored = data }
    }

    private func replace(_ suggestion: DuplicateSuggestion) {
        var decisions = decisions
        decisions.replaced[WorkoutMatch.key(suggestion.workout)] = suggestion.target
        withLarderAnimation { store(decisions) }
        switch suggestion.target {
        case .main:
            TrainingRecords.setMarked(true, day: suggestion.planned, context: context)
        case .extra(let id):
            let extras = (try? context.fetch(FetchDescriptor<ExtraSession>())) ?? []
            if let extra = extras.first(where: { $0.id == id }) { TrainingRecords.setExtraDone(true, extra: extra, context: context) }
        }
        Feedback.play(.success)
    }

    private func keep(_ suggestion: DuplicateSuggestion) {
        var decisions = decisions
        decisions.kept.insert(WorkoutMatch.key(suggestion.workout))
        withLarderAnimation { store(decisions) }
    }
}

/// The card's wording. Pure, so it's tested.
enum DuplicateText {
    static func title(_ suggestion: DuplicateSuggestion) -> String {
        "You had a planned \(suggestion.planned.title.lowercased()) today. Replace it with this \(suggestion.workout.title.lowercased())?"
    }

    static func detail(_ workout: WorkoutRecord) -> String {
        ["From Apple Health", workout.start.formatted(date: .omitted, time: .shortened), "\(workout.minutes) min",
         workout.kcal.map { "\($0) kcal" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// Under a planned session a workout replaced: the workout's own numbers.
    static func replacedLine(_ workout: WorkoutRecord) -> String {
        ["Done: \(workout.title.lowercased())", "\(workout.minutes) min", workout.kcal.map { "\($0) kcal" }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
