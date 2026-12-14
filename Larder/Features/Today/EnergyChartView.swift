import SwiftUI

/// The day's energy chart (Tommy, 14/12, mockup docs/mockups/energy-balance-chart.html): a bar of
/// what's eaten, a dashed maintain line, the target line, and the strip that exercise has added.
/// Blue up to the target and striped above it, never red (guardrails, rule 4).
struct EnergyDayChart: View {
    let day: EnergyDay

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(day.isToday ? "TODAY'S BALANCE" : "THE DAY'S BALANCE")
                    .font(.dm(.caption).weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(.muted)
                Text(day.headline)
                    .font(.dm(.headline))
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(day.subline)
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            EnergyBars(bars: [.init(day: day, label: nil)], maintain: day.maintain, target: day.target,
                       noExerciseTarget: day.noExerciseTarget, labelsOnLines: true)
                .frame(height: 200)
            EnergyLegend(maintain: nil, target: nil, showsExercise: day.exerciseAdded > 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        var text = "\(day.headline). Eaten \(day.eaten) kilocalories, target \(day.target), maintain \(day.maintain)."
        if day.exerciseAdded > 0 { text += " Exercise added \(day.exerciseAdded) to the target." }
        return text
    }
}

/// One bar on the chart.
struct EnergyBar: Identifiable {
    var day: EnergyDay
    /// Under the bar on the week chart ("M", "Today").
    var label: String?
    var action: (() -> Void)? = nil
    var id: Date { day.date }

    init(day: EnergyDay, label: String?, action: (() -> Void)? = nil) {
        self.day = day
        self.label = label
        self.action = action
    }
}

/// Bars against straight lines, shared by the day and week charts so they read the same.
struct EnergyBars: View {
    let bars: [EnergyBar]
    let maintain: Int
    let target: Int
    let noExerciseTarget: Int?
    /// The day chart names its lines in place; the week chart's bars would cover them, so its
    /// legend carries the numbers.
    var labelsOnLines = false

    private var top: Double {
        Double(max(bars.map(\.day.eaten).max() ?? 0, maintain, target, 1)) * 1.12
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let height = proxy.size.height
                let y = { (value: Int) in height * (1 - Double(value) / top) }
                ZStack(alignment: .topLeading) {
                    if let low = noExerciseTarget, low < target {
                        Rectangle()
                            .fill(Color.accenttint)
                            .frame(height: y(low) - y(target))
                            .offset(y: y(target))
                        Rectangle().fill(Color.accentline).frame(height: 1).offset(y: y(low))
                    }
                    HStack(alignment: .bottom, spacing: bars.count == 1 ? 0 : 8) {
                        ForEach(bars) { bar in column(bar, height: height, y: y) }
                    }
                    .padding(.horizontal, bars.count == 1 ? proxy.size.width * 0.36 : 0)
                    line(y(maintain), dashed: true, colour: .muted)
                    line(y(target), dashed: false, colour: .accenttext)
                    Rectangle().fill(Color.line).frame(height: 1).offset(y: height - 1)
                    if labelsOnLines { lineLabels(y: y, width: proxy.size.width) }
                }
            }
            if bars.contains(where: { $0.label != nil }) {
                HStack(spacing: 8) {
                    ForEach(bars) { bar in
                        Text(bar.label ?? "")
                            .font(.dm(.caption).weight(.semibold))
                            .foregroundStyle(bar.day.isToday ? Color.ink : Color.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func column(_ bar: EnergyBar, height: Double, y: (Int) -> Double) -> some View {
        let shape = barShape(bar.day, height: height, y: y)
        if let action = bar.action {
            Button(action: action) { shape.contentShape(.rect) }
                .buttonStyle(.pressable)
                .accessibilityLabel(spokenBar(bar))
                .accessibilityHint("Opens this day on Today")
        } else {
            shape
        }
    }

    private func barShape(_ day: EnergyDay, height: Double, y: (Int) -> Double) -> some View {
        let eatenTop = y(day.eaten), targetTop = y(target)
        let blue = height - max(eatenTop, targetTop)
        return ZStack(alignment: .bottom) {
            if !day.logged && !day.isToday {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(height: height - targetTop)
            } else {
                if bars.count == 1, day.eaten < target {
                    // The room left up to the target, with how much it is.
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.accentline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(height: height - targetTop)
                        .overlay(alignment: .top) {
                            Text("\((target - day.eaten).formatted()) to go")
                                .font(.dm(.caption).weight(.semibold))
                                .foregroundStyle(.accenttext)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.top, max(4, (eatenTop - targetTop) / 2 - 8))
                        }
                }
                VStack(spacing: 0) {
                    if day.eaten > target {
                        EnergyStripes().frame(height: targetTop - eatenTop)
                    }
                    Color.info.frame(height: max(3, blue))
                }
                .clipShape(.rect(cornerRadius: 4))
                .opacity(day.isToday && bars.count > 1 ? 0.55 : 1)
                if bars.count == 1 {
                    Text("\(day.eaten.formatted()) eaten")
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.ink)
                        .fixedSize()
                        .offset(y: -(height - eatenTop) - 6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func line(_ y: Double, dashed: Bool, colour: Color) -> some View {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: 10_000, y: 0))
        }
        .stroke(colour, style: StrokeStyle(lineWidth: 2, dash: dashed ? [5, 4] : []))
        .frame(height: 2)
        .clipped()
        .offset(y: y - 1)
        .accessibilityHidden(true)
    }

    private func lineLabels(y: (Int) -> Double, width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Text("Maintain \(maintain.formatted())")
                .foregroundStyle(.muted)
                .offset(y: y(maintain) - 18)
            Text("Target \(target.formatted())")
                .foregroundStyle(.accenttext)
                .offset(y: y(target) - 18)
            if let low = noExerciseTarget, target - low > 0 {
                let strip = y(low) - y(target)
                if strip >= 14 {
                    Text("+\((target - low).formatted()) exercise")
                        .foregroundStyle(.accenttext)
                        .offset(y: y(target) + strip / 2 - 8)
                }
                Text("\(low.formatted()) no exercise")
                    .font(.dm(.caption2))
                    .foregroundStyle(.muted)
                    .offset(y: y(low) + 3)
            }
        }
        .font(.dm(.caption2).weight(.semibold))
        .frame(maxWidth: width * 0.34, alignment: .leading)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityHidden(true)
    }

    private func spokenBar(_ bar: EnergyBar) -> String {
        let date = bar.day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))
        guard bar.day.logged else { return "\(date): nothing logged" }
        return "\(date): \(bar.day.eaten) kilocalories eaten, \(bar.day.maintain - bar.day.eaten) under maintain"
    }
}

/// What the chart's marks mean. The week chart gives the lines' numbers here.
struct EnergyLegend: View {
    let maintain: Int?
    let target: Int?
    var showsExercise = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .font(.dm(.caption))
        .foregroundStyle(.ink2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var items: some View {
        HStack(spacing: 12) {
            swatch(AnyView(Color.info), "Eaten")
            swatch(AnyView(EnergyStripes()), "Above target")
        }
        HStack(spacing: 12) {
            lineKey(dashed: false, colour: .accenttext, target.map { "Target \($0.formatted())" } ?? "Target")
            lineKey(dashed: true, colour: .muted, maintain.map { "Maintain \($0.formatted())" } ?? "Maintain")
        }
        if showsExercise {
            swatch(AnyView(Color.accenttint.overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.accentline))),
                   "From exercise")
        }
    }

    private func swatch(_ view: AnyView, _ text: String) -> some View {
        HStack(spacing: 5) {
            view.frame(width: 12, height: 12).clipShape(.rect(cornerRadius: 2))
            Text(text)
        }
    }

    private func lineKey(dashed: Bool, colour: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 14, y: 1))
            }
            .stroke(colour, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 2] : []))
            .frame(width: 14, height: 2)
            Text(text)
        }
    }
}

/// Diagonal ink stripes for the part of a day above its target.
struct EnergyStripes: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(path, with: .color(.ink), lineWidth: 1.5)
        }
        .background(Color.seg)
    }
}

#Preview("Day chart · light") {
    EnergyDayChart(day: .sample)
        .padding(16)
        .styleCCard(padding: 0)
        .padding(20)
        .background(Color.bg)
}

#Preview("Day chart · dark") {
    EnergyDayChart(day: .sample)
        .padding(16)
        .styleCCard(padding: 0)
        .padding(20)
        .background(Color.bg)
        .preferredColorScheme(.dark)
}

extension EnergyDay {
    /// 419 eaten against a 1,855 target, 350 of it from exercise.
    static var sample: EnergyDay {
        let balance = EnergyBalance(goal: TodayGoal(profile: BodyProfile(weightKg: 92, heightCm: 183, age: 38, sex: .male),
                                                    kgPerWeek: 0.5, isMaintaining: false, savedTargetKcal: 2_000),
                                    target: TodayTarget(kcal: 1_855, restingKcal: 2_330, activeKcal: 350,
                                                        floorApplied: false, lossKcal: 825, kgPerWeek: 0.5),
                                    eaten: 419)
        return EnergyDay(date: .now, balance: balance, logged: true, isToday: true)
    }
}
