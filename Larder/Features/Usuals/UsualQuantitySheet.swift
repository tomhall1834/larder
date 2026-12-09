import SwiftUI

/// How many, when a usual is tapped in Log food (Tommy, 08/12): one by default, up to ten.
struct UsualQuantitySheet: View {
    let usual: Usual
    let meal: Meal
    var onLog: (Int) -> Void
    @State private var count = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(usual.name)
                    .font(.dm(.title3).weight(.semibold))
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text([usual.amount.map { "\($0) each" }, "\(usual.kcal.formatted()) kcal each"].compactMap { $0 }.joined(separator: " · "))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
            }
            HStack(spacing: 16) {
                QuantityStepper(count: $count, range: 1...10, name: usual.name)
                Spacer()
                Text("\((usual.kcal * count).formatted()) kcal")
                    .font(.dm(.title3).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.ink)
            }
            Button {
                onLog(count)
                dismiss()
            } label: {
                Text(count == 1 ? "Log 1 as \(meal.rawValue)" : "Log \(count) as \(meal.rawValue)")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.styleCFilled)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.bg)
        .presentationDetents([.height(240)])
        .presentationDragIndicator(.visible)
    }
}

/// − count +, each button 44 points.
struct QuantityStepper: View {
    @Binding var count: Int
    var range: ClosedRange<Int>
    var name: String
    /// Smaller circles for a row in a list; the tap area stays 44 points tall.
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 0 : 4) {
            button("minus", enabled: count > range.lowerBound) { count -= 1 }
                .accessibilityLabel("One fewer \(name)")
            Text("\(count)")
                .font(compact ? .dm(.subheadline).weight(.semibold).monospacedDigit() : .dm(.title3).weight(.semibold).monospacedDigit())
                .foregroundStyle(.ink)
                .frame(minWidth: compact ? 18 : 28)
                .contentTransition(.numericText())
            button("plus", enabled: count < range.upperBound) { count += 1 }
                .accessibilityLabel("One more \(name)")
        }
        .accessibilityElement(children: .contain)
    }

    private func button(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withLarderAnimation { action() }
            Feedback.play(.tap)
        } label: {
            Image(systemName: symbol)
                .font(compact ? .dm(.caption2).weight(.bold) : .dm(.subheadline).weight(.bold))
                .foregroundStyle(enabled ? Color.accenttext : Color.muted)
                .frame(width: compact ? 24 : 36, height: compact ? 24 : 36)
                .overlay(Circle().strokeBorder(enabled ? Color.accentline : Color.linesoft, lineWidth: StyleC.border))
                .frame(width: compact ? 32 : 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
    }
}

#Preview("How many · light") {
    Color.bg.sheet(isPresented: .constant(true)) {
        UsualQuantitySheet(usual: Usual(name: "Flat white", kind: .snack, nutrition: Nutrition(kcal: 110), amount: "1 portion"),
                           meal: .snack) { _ in }
    }
    .preferredColorScheme(.light)
}

#Preview("How many · dark") {
    Color.bg.sheet(isPresented: .constant(true)) {
        UsualQuantitySheet(usual: Usual(name: "Flat white", kind: .snack, nutrition: Nutrition(kcal: 110), amount: "1 portion"),
                           meal: .snack) { _ in }
    }
    .preferredColorScheme(.dark)
}
