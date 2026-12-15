import SwiftData
import SwiftUI

/// What's typed into Goal setup. Pure, so the parsing is tested.
struct GoalDraft: Equatable {
    var weight = ""
    var goal = ""
    var height = ""
    var age = ""
    var sex: BiologicalSex?
    var rate: WeightLossRate = .recommended

    /// Fills blanks from Apple Health (weight as the 7-day average). Never overwrites what's typed.
    mutating func fill(from health: HealthSnapshot) {
        if weight.isEmpty, let kg = health.averageWeightKg { weight = Self.text(kg) }
        if height.isEmpty, let cm = health.heightCm { height = Self.text(cm, digits: 0) }
        if age.isEmpty, let years = health.age { age = String(years) }
        if sex == nil { sex = health.sex }
    }

    /// The saved goal fills what Health didn't. Weight included (Tommy, 08/12): with no recent
    /// weigh-ins in Health, the weight typed last time used to come back blank.
    mutating func fill(from goal: GoalRecord) {
        self.goal = Self.text(goal.goalWeightKg)
        rate = goal.rate
        if weight.isEmpty, goal.startWeightKg > 0 { weight = Self.text(goal.startWeightKg) }
        if height.isEmpty { height = Self.text(goal.heightCm, digits: 0) }
        if age.isEmpty { age = String(goal.age) }
        if sex == nil { sex = goal.sex }
    }

    var profile: BodyProfile? {
        guard let weight = Self.number(weight), let height = Self.number(height),
              let age = Int(age.trimmingCharacters(in: .whitespaces)), let sex else { return nil }
        return BodyProfile(weightKg: weight, heightCm: height, age: age, sex: sex)
    }

    var goalKg: Double? { Self.number(goal) }

    func plan(averageActiveKcal: Double?) -> Result<CaloriePlan, CaloriePlan.Problem>? {
        guard let profile, let goalKg else { return nil }
        return CalorieTarget.plan(profile: profile, goalWeightKg: goalKg, rate: rate, averageActiveKcal: averageActiveKcal)
    }

    /// Accepts "84.5" and "84,5".
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    static func text(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_GB")))
    }
}

/// Goal setup, as in the design: your numbers (from Apple Health where it has them),
/// how fast, and the daily target with its guardrails. Unfolded, the target sits beside the inputs.
struct GoalView: View {
    @Environment(HealthModel.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \GoalRecord.createdAt, order: .reverse) private var goals: [GoalRecord]

    @State private var draft = GoalDraft()
    @State private var filled = false
    @State private var saveError: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case weight, goal, height, age }

    private var result: Result<CaloriePlan, CaloriePlan.Problem>? {
        draft.plan(averageActiveKcal: health.snapshot.averageActiveKcal)
    }

    private var plan: CaloriePlan? {
        if case .success(let plan) = result { return plan }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 24) {
                            VStack(alignment: .leading, spacing: 20) { numbers; speed }
                            VStack(alignment: .leading, spacing: 16) { targetCard; caveat }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 20) {
                            numbers
                            speed
                            targetCard
                            caveat
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.bg)
            .navigationTitle("Your goal")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { saveBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
        }
        .tint(.accent)
        .task {
            await health.refresh()
            guard !filled else { return }
            filled = true
            draft.fill(from: health.snapshot)
            if let goal = goals.first { draft.fill(from: goal) }
        }
        .alert("Couldn't save your goal", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: Your numbers

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                numberRow("Current weight", text: $draft.weight, unit: "kg", field: .weight,
                          fromHealth: health.snapshot.averageWeightKg != nil,
                          note: health.snapshot.averageWeightKg != nil ? "7-day average"
                            : goals.first.map { "Saved \($0.createdAt.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB"))))" })
                divider
                numberRow("Goal weight", text: $draft.goal, unit: "kg", field: .goal, fromHealth: false, note: nil)
                divider
                numberRow("Height", text: $draft.height, unit: "cm", field: .height,
                          fromHealth: health.snapshot.heightCm != nil, note: nil)
                divider
                numberRow("Age", text: $draft.age, unit: "years", field: .age,
                          fromHealth: health.snapshot.age != nil, note: nil)
                divider
                sexRow
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)

            if health.status == .notAsked {
                Button {
                    Task {
                        await health.connect()
                        draft.fill(from: health.snapshot)
                    }
                } label: {
                    Label("Fill in from Apple Health", systemImage: "heart.text.square")
                        .font(.dm(.subheadline).weight(.semibold))
                        .frame(minHeight: 44)
                }
                .foregroundStyle(.accenttext)
            } else if health.status == .unavailable || health.snapshot.isEmpty {
                Text("Apple Health has no numbers for you yet, so type them in.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
            }
        }
    }

    private var divider: some View { Divider().overlay(Color.linesoft) }

    private func numberRow(_ title: String, text: Binding<String>, unit: String, field: Field,
                           fromHealth: Bool, note: String?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.ink)
                if fromHealth || note != nil {
                    Text([fromHealth ? "Apple Health" : nil, note].compactMap(\.self).joined(separator: " · "))
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            TextField("–", text: text)
                .keyboardType(field == .age ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.dm(.body).monospacedDigit().weight(.semibold))
                .foregroundStyle(.ink)
                .focused($focus, equals: field)
                .frame(maxWidth: 90)
                .accessibilityLabel("\(title) in \(unit)")
            Text(unit)
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .frame(width: 40, alignment: .leading)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .contentShape(.rect)
        .onTapGesture { focus = field }
    }

    private var sexRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sex")
                    .font(.dm(.subheadline).weight(.medium))
                    .foregroundStyle(.ink)
                Text(health.snapshot.sex != nil ? "Apple Health" : "For your resting energy")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
            Spacer()
            Picker("Sex", selection: $draft.sex) {
                Text("Choose").tag(BiologicalSex?.none)
                ForEach(BiologicalSex.allCases) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .frame(minHeight: 52)
    }

    // MARK: How fast

    private var speed: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("HOW FAST?")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            ForEach(WeightLossRate.allCases) { rate in
                let selected = draft.rate == rate
                Button { draft.rate = rate } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                            .font(.dm(.title3))
                            .foregroundStyle(selected ? Color.accent : Color.linestrong)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rate.title)
                                .font(.dm(.subheadline).weight(.semibold))
                                .foregroundStyle(.ink)
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(rate.subtitle)
                                    .font(.dm(.caption))
                                    .foregroundStyle(.muted)
                                Spacer(minLength: 0)
                                if rate == .recommended {
                                    Text("Recommended")
                                        .font(.dm(.caption2).weight(.semibold))
                                        .foregroundStyle(.accenttext)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.accenttint, in: .capsule)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(14)
                    .styleCCard(padding: 0)
                    .overlay(RoundedRectangle(cornerRadius: StyleC.radius)
                        .strokeBorder(selected ? Color.accent : Color.line, lineWidth: selected ? 2 : 1))
                    .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    // MARK: Target

    @ViewBuilder
    private var targetCard: some View {
        switch result {
        case .success(let plan):
            VStack(alignment: .leading, spacing: 6) {
                Text("Your daily target")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                Text("\(plan.targetKcal.formatted()) kcal")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(.ink)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: plan.targetKcal)
                Text(GoalText.summary(plan, goalKg: draft.goalKg ?? 0))
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Worked out from your Apple Health data and your usual activity. It's reviewed every 2 weeks against your actual weight trend.")
                    .font(.dm(.footnote))
                    .foregroundStyle(.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
            .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.accentline))
        case .failure(let problem):
            Text(GoalText.problem(problem))
                .font(.dm(.subheadline))
                .foregroundStyle(.warntext)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.warntint, in: .rect(cornerRadius: StyleC.radius))
        case nil:
            Text("Fill in your numbers and goal weight to see your daily target.")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .styleCCard(padding: 0)
        }
    }

    private var caveat: some View {
        Text(GoalText.caveat)
            .font(.dm(.footnote))
            .foregroundStyle(.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var saveBar: some View {
        // While typing it hides the keyboard instead: the keyboard's own toolbar Done was cut off
        // by the sheet's edge on the folded Duo (Tommy, 15/12).
        Button { if focus != nil { focus = nil } else { save() } } label: {
            Text(focus != nil ? "Done" : "Save goal")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(plan == nil && focus == nil ? Color.linestrong : Color.accent, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .disabled(plan == nil && focus == nil)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    private func save() {
        guard let plan, let profile = draft.profile, let goalKg = draft.goalKg else { return }
        context.insert(GoalRecord(profile: profile, goalWeightKg: goalKg, rate: draft.rate, plan: plan))
        do {
            try context.save()
            dismiss()
        } catch {
            saveError = "Your goal wasn't saved. Please try again."
        }
    }
}

/// Wording for the target card. Pure, so it's tested. No shaming, just the facts.
enum GoalText {
    /// Goal setup's medical caveat (guardrails, rule 6).
    static let caveat = "The app won't plan faster than about 1 kg a week, or set a target below a safe minimum. If you have a health condition, check with your GP first."
    /// Under Today (guardrails, rule 7, changed by Tommy on 07/12: today's actual burn counts).
    static let todayNote = "Today's target is your resting energy plus what your Apple Watch has burned today, less your weekly loss. It goes up through the day as you move. Watch estimates can run high."

    static func activeTileDetail(_ target: TodayTarget?) -> String {
        target?.usesToday == true ? "Added to today's target" : "Your average is used until there's Watch data"
    }

    /// How today's target is made up, under the ring.
    static func targetLine(_ target: TodayTarget) -> String {
        guard let resting = target.restingKcal, let active = target.activeKcal else {
            return "From your usual activity, until your Watch records some today"
        }
        let line = "Resting \(resting.formatted()) + \(active.formatted()) burned today"
        return target.floorApplied ? line + " · safe minimum applies" : line
    }

    static func summary(_ plan: CaloriePlan, goalKg: Double) -> String {
        if plan.isMaintaining {
            return "That's about what you use in a day, to stay at a steady weight."
        }
        var text = ""
        if plan.floorApplied {
            text = "Raised to the safe minimum, so you'd lose about \(GoalDraft.text(plan.expectedKgPerWeek, digits: 2)) kg a week instead. "
        } else {
            text = "About \(plan.maintenanceKcal - plan.targetKcal) kcal under what you use in a day. "
        }
        if let weeks = plan.weeksToGoal {
            text += "Around \(weeks) weeks to \(GoalDraft.text(goalKg)) kg."
        }
        return text
    }

    static func problem(_ problem: CaloriePlan.Problem) -> String {
        switch problem {
        case .goalBelowHealthyWeight(let minimumKg):
            "That goal is below a healthy weight for your height. Stockfit can plan down to \(GoalDraft.text(minimumKg)) kg."
        case .under18:
            "Stockfit's targets are for adults. If you're under 18, talk to your GP about weight."
        case .outOfRange:
            "Check your numbers. Weights need to be between 30 and 300 kg, and height between 120 and 230 cm."
        }
    }
}

#Preview("Goal · light") {
    GoalView()
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview(withGoal: false))
        .preferredColorScheme(.light)
}

#Preview("Goal · dark") {
    GoalView()
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview(withGoal: false))
        .preferredColorScheme(.dark)
}
