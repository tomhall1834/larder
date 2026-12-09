import SwiftUI

/// Tap-to-start chips under a step that mentions a time (LARD-82).
struct StepTimerChips: View {
    let recipe: String
    let step: Int
    let text: String
    var timers: CookTimers = .shared

    var body: some View {
        let durations = StepDurations.find(in: text)
        if !durations.isEmpty {
            FlowingChips {
                ForEach(Array(durations.enumerated()), id: \.offset) { index, duration in
                    chip(duration, index: index)
                }
            }
        }
    }

    private func chip(_ duration: StepDuration, index: Int) -> some View {
        let running = timers.timer(recipe: recipe, step: step, index: index)
        return Button {
            Feedback.play(.tap)
            withLarderAnimation { _ = timers.start(recipe: recipe, step: step, index: index, seconds: duration.seconds) }
        } label: {
            Label(running == nil ? duration.label : "Restart \(duration.label)", systemImage: "timer")
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(.accenttext)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Color.accenttint, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(running == nil ? "Start" : "Restart") timer, \(duration.label), step \(step)")
    }
}

private struct FlowingChips<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

/// The running timers, pinned above "Cooked it".
struct TimerTray: View {
    var timers: CookTimers = .shared

    var body: some View {
        if !timers.timers.isEmpty {
            VStack(spacing: 6) {
                // Two rows show; more scroll, so the tray never covers the recipe.
                if timers.timers.count > 2 {
                    ScrollView { rows }.frame(height: 124)
                } else {
                    rows
                }
                if timers.notificationsOff {
                    Text("Notifications are off, so keep Stockfit open to hear the timer.")
                        .font(.dm(.caption))
                        .foregroundStyle(.warntext)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .background(Color.bg)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    private var rows: some View {
        VStack(spacing: 6) {
            ForEach(timers.timers) { timer in
                TimerRow(timer: timer, timers: timers)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }
}

private struct TimerRow: View {
    let timer: CookTimer
    let timers: CookTimers

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let done = timer.isFinished(at: context.date)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(done ? "Done" : CookTimer.clock(timer.remaining(at: context.date)))
                        .font(.dm(.title3).weight(.bold).monospacedDigit())
                        .foregroundStyle(done ? Color.accenttext : Color.ink)
                    Text(timer.isPaused ? "Paused · \(timer.title)" : timer.title)
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                Button { Feedback.play(.tap); timers.addMinute(timer.id) } label: {
                    Text("+1 min").font(.dm(.subheadline).weight(.semibold)).frame(minWidth: 56, minHeight: 44).contentShape(.rect)
                }
                if !done {
                    icon(timer.isPaused ? "play.fill" : "pause.fill", label: timer.isPaused ? "Resume" : "Pause") {
                        if timer.isPaused { timers.resume(timer.id) } else { timers.pause(timer.id) }
                    }
                }
                icon("xmark", label: done ? "Dismiss" : "Cancel") { withLarderAnimation { timers.cancel(timer.id) } }
            }
            .buttonStyle(.pressable)
            .foregroundStyle(.ink)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: 58)
            .background(done ? Color.accenttint : Color.surface, in: .rect(cornerRadius: StyleC.radius))
        }
    }

    private func icon(_ name: String, label: String, action: @escaping () -> Void) -> some View {
        Button { Feedback.play(.tap); action() } label: {
            Image(systemName: name).font(.dm(.body).weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("\(label) timer, step \(timer.step)")
    }
}

@MainActor
private func previewTimers() -> CookTimers {
    let timers = CookTimers(notifier: LocalTimerNotifier(), defaults: UserDefaults(suiteName: "preview.timers")!)
    if timers.timers.isEmpty { timers.start(recipe: "Chicken pie", step: 3, seconds: 1500) }
    return timers
}

#Preview("Timers · light") {
    VStack {
        StepTimerChips(recipe: "Chicken pie", step: 3, text: "Bake 25-30 min, then rest for 5 minutes.")
        TimerTray(timers: previewTimers())
    }
    .padding().background(Color.bg).preferredColorScheme(.light)
}

#Preview("Timers · dark") {
    VStack {
        StepTimerChips(recipe: "Chicken pie", step: 3, text: "Bake 25-30 min, then rest for 5 minutes.")
        TimerTray(timers: previewTimers())
    }
    .padding().background(Color.bg).preferredColorScheme(.dark)
}
