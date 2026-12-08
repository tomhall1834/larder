import SwiftUI

/// One screen: calories left today and today's session, with Start and Mark done.
/// watchOS ignores the dark variants in the asset catalogue, so apart from `accent` this uses
/// the system's semantic styles (primary, secondary, quaternary), which suit the black face.
struct GlanceView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let glance = model.glance, glance.isCurrent() {
                        calories(glance)
                        sessionCard(glance)
                    } else {
                        waiting
                    }
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("Larder")
            .alert("Couldn't start", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                Button("OK") { model.problem = nil }
            } message: {
                Text(model.problem ?? "")
            }
        }
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "iphone")
                .font(.title2)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)
            Text("Open Stockfit on your iPhone")
                .font(.headline)
            Text("Today's calories and workout appear here once it has updated.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func calories(_ glance: WatchGlance) -> some View {
        if let remaining = glance.remainingKcal {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: glance.ringFraction)
                        .stroke(Color.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(abs(remaining).formatted())
                        .font(.system(.title2, design: .rounded, weight: .bold).monospacedDigit())
                        // "1,400" at the largest text sizes: shrink rather than wrap the number.
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(remaining >= 0 ? "kcal left" : "above target")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(glance.calorieText ?? "")
        } else {
            Text("Set a calorie goal on your iPhone to see what's left today.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func sessionCard(_ glance: WatchGlance) -> some View {
        if let kind = glance.session {
            VStack(alignment: .leading, spacing: 8) {
                Text("TODAY")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(glance.custom?.title ?? kind.shortTitle)
                    .font(.headline)
                Text(detail(kind, glance))
                    .font(.footnote)
                    .foregroundStyle(glance.status == .done ? AnyShapeStyle(Color.accent) : AnyShapeStyle(.secondary))

                if glance.status == .toDo {
                    if glance.canStartOnWatch {
                        Button {
                            Task { await model.startWorkout() }
                        } label: {
                            Label("Start", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .tint(Color.accent)
                    } else {
                        Text("Start in the Fitness app on your iPhone.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Mark as done") { model.markDone() }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: .rect(cornerRadius: 14))
        } else {
            Text("Set up your training plan on your iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func detail(_ kind: SessionKind, _ glance: WatchGlance) -> String {
        switch glance.status {
        case .rest: "Rest day. Stretch if you like."
        case .done: "Done today"
        case .toDo: glance.custom.map { "\($0.minutes) min · \($0.focus)" } ?? kind.subtitle
        }
    }
}

#Preview("Glance · to do") {
    GlanceView()
        .environment(WatchModel(preview: WatchGlance(day: Calendar.current.startOfDay(for: .now), targetKcal: 1890,
                                                     eatenKcal: 490, session: .walk, status: .toDo, week: 3, sentAt: .now)))
}

#Preview("Glance · Fitness+") {
    GlanceView()
        .environment(WatchModel(preview: WatchGlance(day: Calendar.current.startOfDay(for: .now), targetKcal: 1890,
                                                     eatenKcal: 2010, session: .hiit, status: .toDo, week: 3, sentAt: .now)))
}

#Preview("Glance · largest text") {
    GlanceView()
        .environment(WatchModel(preview: WatchGlance(day: Calendar.current.startOfDay(for: .now), targetKcal: 2400,
                                                     eatenKcal: 1000, session: .strengthA, status: .toDo, week: 3, sentAt: .now)))
        .dynamicTypeSize(.accessibility3)
}

#Preview("Glance · waiting") {
    GlanceView()
        .environment(WatchModel(preview: nil))
}
