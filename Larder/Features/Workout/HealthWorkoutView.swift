import Charts
import SwiftUI

/// The breakdown of a workout recorded by the Watch or Fitness+ (LARD-113): time, energy,
/// distance and pace, heart rate over the session and time in each zone. Side by side when the
/// Duo is open.
struct HealthWorkoutView: View {
    let workout: WorkoutRecord

    @Environment(HealthModel.self) private var health
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var detail: WorkoutDetail?
    @State private var loaded = false

    private var stats: [WorkoutBreakdown.Stat] { WorkoutBreakdown.stats(workout, detail: detail) }
    private var maxBPM: Int? { WorkoutBreakdown.maxHeartRate(age: health.snapshot.age) }
    private var zones: [WorkoutBreakdown.ZoneTime] { WorkoutBreakdown.zones(detail?.heart ?? [], max: maxBPM) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 16) { statGrid; counts }
                        VStack(alignment: .leading, spacing: 16) { heartCard; zoneCard }
                    }
                } else {
                    statGrid
                    heartCard
                    zoneCard
                    counts
                }
                if loaded, detail == nil { missing }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .background(Color.bg)
        // The header has the name, so the bar stays empty.
        .navigationBarTitleDisplayMode(.inline)
        .task(id: workout.healthID) {
            detail = await health.detail(for: workout)
            loaded = true
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: workout.activity.symbol)
                .font(.dm(.title2))
                .foregroundStyle(.accenttext)
                .frame(width: 52, height: 52)
                .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.title)
                    .font(.larderTitle)
                    .foregroundStyle(.ink)
                Text(workout.start.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB"))))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                Text(WorkoutBreakdown.sourceLine(workout, detail: detail))
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(workout.isFitnessPlus ? Color.info : Color.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
            ForEach(stats) { stat in
                VStack(alignment: .leading, spacing: 3) {
                    Text(stat.title)
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                    Text(stat.value)
                        .font(.dm(.title3).monospacedDigit().weight(.semibold))
                        .foregroundStyle(.ink)
                    if let detail = stat.detail {
                        Text(detail)
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                .padding(14)
                .styleCCard(padding: 0)
                .accessibilityElement(children: .combine)
            }
        }
        .redacted(reason: loaded ? [] : .placeholder)
    }

    @ViewBuilder
    private var heartCard: some View {
        if let detail, detail.heart.count > 1 {
            VStack(alignment: .leading, spacing: 10) {
                Text("HEART RATE")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                Chart {
                    ForEach(detail.heart, id: \.minute) { point in
                        AreaMark(x: .value("Minute", point.minute), yStart: .value("Low", lowest(detail)),
                                 yEnd: .value("Heart rate", point.bpm))
                            .foregroundStyle(Color.accent.opacity(0.15))
                        LineMark(x: .value("Minute", point.minute), y: .value("Heart rate", point.bpm))
                            .foregroundStyle(Color.accent)
                            .interpolationMethod(.catmullRom)
                    }
                    if let average = detail.averageBPM {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Color.muted)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .bottom, alignment: .trailing) {
                                Text("Average \(average)")
                                    .font(.dm(.caption2))
                                    .foregroundStyle(.muted)
                            }
                    }
                }
                .chartYScale(domain: lowest(detail)...((detail.heart.map(\.bpm).max() ?? 180) + 10))
                .chartXScale(domain: 0...max(detail.heart.last?.minute ?? 1, 1))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.linesoft)
                        AxisValueLabel { if let minute = value.as(Int.self) { Text("\(minute) min") } }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                        AxisGridLine().foregroundStyle(Color.linesoft)
                        AxisValueLabel()
                    }
                }
                .frame(height: 170)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(heartSummary(detail))
            }
            .padding(16)
            .styleCCard(padding: 0)
        }
    }

    private func lowest(_ detail: WorkoutDetail) -> Int {
        max(0, (detail.heart.map(\.bpm).min() ?? 60) - 10)
    }

    private func heartSummary(_ detail: WorkoutDetail) -> String {
        let bpm = detail.heart.map(\.bpm)
        return "Heart rate from \(bpm.min() ?? 0) to \(bpm.max() ?? 0) beats a minute, average \(detail.averageBPM ?? 0)."
    }

    @ViewBuilder
    private var zoneCard: some View {
        if !zones.isEmpty, let maxBPM {
            let longest = max(zones.map(\.minutes).max() ?? 1, 1)
            VStack(alignment: .leading, spacing: 10) {
                Text("TIME IN EACH ZONE")
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(.muted)
                ForEach(zones.reversed()) { zone in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Zone \(zone.zone.rawValue) · \(zone.zone.name)")
                                .font(.dm(.subheadline).weight(.medium))
                                .foregroundStyle(.ink)
                            Spacer()
                            Text("\(zone.minutes) min")
                                .font(.dm(.subheadline).monospacedDigit())
                                .foregroundStyle(zone.minutes > 0 ? Color.ink : Color.muted)
                        }
                        GeometryReader { proxy in
                            Capsule()
                                .fill(Color.accent.opacity(0.3 + Double(zone.zone.rawValue) * 0.14))
                                .frame(width: max(zone.minutes > 0 ? 6 : 0,
                                                  proxy.size.width * Double(zone.minutes) / Double(longest)))
                        }
                        .frame(height: 8)
                        .background(Color.seg, in: .capsule)
                        Text(zone.upperBPM.map { "\(zone.lowerBPM)–\($0) bpm" } ?? "\(zone.lowerBPM)+ bpm")
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("From an estimated maximum of \(maxBPM) bpm for your age (208 − 0.7 × age).")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .padding(16)
            .styleCCard(padding: 0)
        }
    }

    private var counts: some View {
        Label(WorkoutBreakdown.countsLine(workout, isToday: Calendar.current.isDateInToday(workout.start)),
              systemImage: "checkmark.circle.fill")
            .font(.dm(.subheadline))
            .foregroundStyle(.ink2)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
    }

    private var missing: some View {
        Text("Apple Health didn't share more for this workout. To see heart rate and distance, let Stockfit read them in Settings › Health › Data Access & Devices › Stockfit.")
            .font(.dm(.footnote))
            .foregroundStyle(.muted)
    }
}

/// The breakdown in a sheet, for rows outside a navigation stack.
struct HealthWorkoutSheet: View {
    let workout: WorkoutRecord
    @Environment(\.dismiss) private var dismiss
    @Environment(HealthModel.self) private var health

    var body: some View {
        NavigationStack {
            HealthWorkoutView(workout: workout)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                    // An accidental start can be hidden (LARD-141). It stays in Apple Health.
                    ToolbarItem(placement: .primaryAction) {
                        Button("Hide") {
                            withLarderAnimation { health.hide(workout) }
                            dismiss()
                        }
                        .accessibilityHint("Hides this workout in Stockfit. It stays in Apple Health.")
                    }
                }
        }
    }
}

private extension WorkoutRecord {
    static var previewRun: WorkoutRecord {
        WorkoutRecord(start: .now.addingTimeInterval(-3 * 3600), minutes: 34, activity: .run, name: "Run", kcal: 382,
                      healthID: UUID())
    }
}

#Preview("Health workout · light") {
    let run = WorkoutRecord.previewRun
    var snapshot = HealthSnapshot.sample
    snapshot.workouts.append(run)
    return NavigationStack { HealthWorkoutView(workout: run) }
        .environment(HealthModel.preview(snapshot))
        .preferredColorScheme(.light)
}

#Preview("Health workout · dark") {
    let run = WorkoutRecord.previewRun
    var snapshot = HealthSnapshot.sample
    snapshot.workouts.append(run)
    return NavigationStack { HealthWorkoutView(workout: run) }
        .environment(HealthModel.preview(snapshot))
        .preferredColorScheme(.dark)
}
