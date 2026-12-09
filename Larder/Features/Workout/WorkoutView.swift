import SwiftUI
import WorkoutKit

/// One session, as in the Workout design: an animated diagram of the current exercise, the list,
/// "Open Fitness+" and "Start on Watch". Fitness+ can only be opened, not linked to a specific
/// workout, and the Watch gets a WorkoutKit plan (docs/decisions.md, section 7).
struct WorkoutView: View {
    let day: PlannedDay
    let week: Int
    let isDone: Bool
    let isMarked: Bool
    let setMarked: (Bool) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current = 0
    @State private var showingWatch = false
    @State private var fitnessHelp: String?

    private var exercises: [Exercise] { day.exercises(week: week) }
    private var exercise: Exercise { exercises[min(current, exercises.count - 1)] }
    private var watchPlan: WorkoutPlan? { WatchWorkout.plan(for: day, week: week) }

    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    diagramCard
                    if exercises.count > 1 { list }
                    doneButton
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            buttons
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .background(Color.bg)
        .modifier(WatchPreview(plan: watchPlan, isPresented: $showingWatch))
        .alert("Open Fitness+", isPresented: .constant(fitnessHelp != nil)) {
            Button("OK") { fitnessHelp = nil }
        } message: {
            Text(fitnessHelp ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(day.shortTitle)
                .font(.larderTitle)
                .foregroundStyle(.ink)
            Text(detailLine)
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
            if let note = day.custom?.note {
                Label(note, systemImage: "sparkles")
                    .font(.dm(.footnote))
                    .foregroundStyle(.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
    }

    private var detailLine: String {
        if day.custom != nil { return day.subtitle }
        return switch day.kind {
        case .strengthA: "Full body · \(day.kind.minutes) min · bodyweight"
        case .strengthB: "Full body · \(day.kind.minutes) min · 2 dumbbells"
        case .hiit: "Intervals · \(day.kind.minutes) min · Fitness+"
        case .walk, .longCardio: day.kind.subtitle
        case .rest: "Rest day · stretching is optional"
        }
    }

    /// Exercises Claude wrote may have no diagram (LARD-93): a plain symbol stands in.
    @ViewBuilder
    private var diagram: some View {
        if exercise.move == .other {
            Image(systemName: "figure.mixed.cardio")
                .font(.system(size: 64))
                .foregroundStyle(.info)
                .accessibilityHidden(true)
        } else {
            ExerciseDiagram(move: exercise.move, usesWeight: [.squat, .row, .deadlift].contains(exercise.move) && day.kind == .strengthB)
        }
    }

    private var diagramCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            diagram
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .background(Color.seg, in: .rect(cornerRadius: StyleC.radius))
                .overlay(alignment: .bottomTrailing) {
                    Text(exercise.move == .other ? "No diagram for this one" : reduceMotion ? "Still · Reduce Motion is on" : "Animated · loops")
                        .font(.dm(.caption2))
                        .foregroundStyle(.muted)
                        .padding(8)
                }
                .id(exercise.id)
            HStack(alignment: .firstTextBaseline) {
                Text(exercise.name)
                    .font(.serif(.title3))
                    .foregroundStyle(.ink)
                Spacer()
                Text(exercise.dose)
                    .font(.dm(.subheadline).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.ink)
            }
            Text(exercise.howTo)
                .font(.dm(.subheadline))
                .foregroundStyle(.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if exercises.count > 1 {
                Text("Rest about \(SessionContent.restBetweenSets) seconds between sets.")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
        }
        .padding(14)
        .styleCCard(padding: 0)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(exercises.enumerated()), id: \.element.id) { index, item in
                Button { withAnimation(.snappy) { current = index } } label: {
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.dm(.caption).weight(.semibold))
                            .foregroundStyle(Color.onaccent)
                            .frame(width: 22, height: 22)
                            .background(index == current ? Color.accent : Color.linestrong, in: .circle)
                        Text(item.name).font(.dm(.subheadline)).foregroundStyle(.ink)
                        Spacer()
                        Text(item.dose).font(.dm(.subheadline).monospacedDigit()).foregroundStyle(.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(index == current ? [.isButton, .isSelected] : .isButton)
                if index < exercises.count - 1 { Divider().overlay(Color.linesoft) }
            }
        }
        .padding(.horizontal, 14)
        .styleCCard(padding: 0)
    }

    @ViewBuilder
    private var doneButton: some View {
        if !day.kind.isRest {
            if isDone && !isMarked {
                Label("Recorded in Apple Health", systemImage: "checkmark.circle.fill")
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.accenttext)
            } else {
                Button { setMarked(!isMarked) } label: {
                    Label(isMarked ? "Marked as done" : "Mark as done",
                          systemImage: isMarked ? "checkmark.circle.fill" : "circle")
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(.accenttext)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.pressable)
                .accessibilityHint(isMarked ? "Untick this session" : "For a workout your Watch didn't record")
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if !day.kind.isRest {
            HStack(spacing: 10) {
                Button(action: openFitness) {
                    Text("Open Fitness+")
                        .font(.dm(.body).weight(.semibold))
                        .foregroundStyle(watchPlan == nil ? Color.onaccent : Color.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(watchPlan == nil ? Color.accent : Color.clear, in: .rect(cornerRadius: StyleC.radius))
                        .overlay {
                            if watchPlan != nil { RoundedRectangle(cornerRadius: StyleC.radius).strokeBorder(Color.ink) }
                        }
                }
                .buttonStyle(.pressable)
                .accessibilityHint("Opens the Fitness app")
                if watchPlan != nil {
                    Button { showingWatch = true } label: {
                        Text("Start on Watch")
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(Color.onaccent)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityHint("Sends this workout to the Workout app on your Apple Watch")
                }
            }
        }
    }

    private func openFitness() {
        guard let url = URL(string: "fitnessapp://") else { return }
        let help = FitnessLink.help(for: day.kind)
        openURL(url) { accepted in
            if !accepted { fitnessHelp = help }
        }
    }
}

/// What to say when the Fitness app can't be opened. There's no link to a specific workout.
enum FitnessLink {
    static func help(for kind: SessionKind) -> String {
        switch kind {
        case .hiit: "Open the Fitness app and choose a \(kind.minutes)-minute HIIT workout."
        case .strengthA, .strengthB: "Open the Fitness app and choose a \(kind.minutes)-minute Strength workout, or follow the exercises here."
        case .walk, .longCardio: "Open the Fitness app and choose Time to Walk, or just start a walk on your Watch."
        case .rest: "Open the Fitness app and choose a short Mindful Cooldown or Yoga session."
        }
    }
}

/// Apple's WorkoutKit preview sheet, which sends the plan to the Watch.
private struct WatchPreview: ViewModifier {
    let plan: WorkoutPlan?
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
        if let plan {
            content.workoutPreview(plan, isPresented: $isPresented)
        } else {
            content
        }
    }
}

#Preview("Workout · light") {
    WorkoutView(day: PlannedDay(date: .now, kind: .strengthB), week: 3, isDone: false, isMarked: false, setMarked: { _ in })
        .preferredColorScheme(.light)
}

#Preview("Workout · dark") {
    WorkoutView(day: PlannedDay(date: .now, kind: .strengthB), week: 3, isDone: false, isMarked: false, setMarked: { _ in })
        .preferredColorScheme(.dark)
}

#Preview("Workout · Fitness+") {
    WorkoutView(day: PlannedDay(date: .now, kind: .hiit), week: 3, isDone: true, isMarked: false, setMarked: { _ in })
}
