import SwiftUI

/// Today's balance beside the ring (Tommy, 07/12): out (resting for the day plus active so far),
/// in (eaten), how far under against the aim, and "If I eat X today, burn Y".
struct EnergyBalanceView: View {
    let balance: EnergyBalance
    let day: Date
    /// A past day (Tommy, 14/12) shows what happened, without the "If I eat" helper.
    var isToday = true

    @State private var eat: Int?

    private var planned: Int { eat ?? balance.suggestedEat }

    /// Beside the ring: the heading and how far under or over.
    static func summary(_ balance: EnergyBalance, isToday: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(isToday ? "TODAY'S BALANCE" : "THE DAY'S BALANCE")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            Text(balance.balanceText)
                .font(.dm(.headline))
                .foregroundStyle(balance.isOnTrack ? Color.accenttext : Color.ink)
                .fixedSize(horizontal: false, vertical: true)
            if balance.kgPerWeek > 0 {
                Text("For \(balance.kgPerWeek.formatted()) kg a week")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                row("Out", balance.activeKcal == nil ? (isToday ? "A usual day (no Watch data yet)" : "A usual day (no Watch data)") : "Resting (whole day)",
                    balance.restingKcal.formatted())
                row(nil, isToday ? "Active so far (Watch)" : "Active (Watch)", balance.activeKcal.map { "+\($0.formatted())" } ?? "–")
                Divider().overlay(Color.linesoft).gridCellColumns(3)
                row(nil, "Burned", balance.burnedKcal.formatted(), bold: true)
                row("In", "Eaten", balance.eatenKcal.formatted(), bold: true)
            }
            if isToday { ifIEat }
        }
        .onChange(of: day) { eat = nil }
    }

    private var ifIEat: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("If I eat")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink)
                    Text(planned.formatted())
                        .font(.dm(.headline).monospacedDigit())
                        .foregroundStyle(.ink)
                        .contentTransition(.numericText())
                    Spacer(minLength: 4)
                    Stepper("If I eat \(planned) calories today", value: Binding(get: { planned }, set: { eat = $0 }),
                            in: balance.eatRange, step: 100)
                        .labelsHidden()
                }
                Text(balance.burnText(toEat: planned))
                    .font(.dm(.caption))
                    .foregroundStyle(.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(EnergyBalance.tradeText)
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            .padding(10)
            .background(Color.bg, in: .rect(cornerRadius: StyleC.radius))
    }

    private func row(_ group: String?, _ label: String, _ value: String, bold: Bool = false) -> some View {
        GridRow {
            Text(group?.uppercased() ?? "")
                .font(.dm(.caption2).weight(.semibold))
                .foregroundStyle(.muted)
            Text(label)
                .font(bold ? .dm(.subheadline).weight(.semibold) : .dm(.caption))
                .foregroundStyle(bold ? Color.ink : Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font((bold ? Font.dm(.subheadline).weight(.semibold) : .dm(.caption)).monospacedDigit())
                .foregroundStyle(bold ? Color.ink : Color.ink2)
                .gridColumnAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
