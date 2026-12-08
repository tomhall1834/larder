import SwiftUI

/// Confirms what "Cooked it" takes off the pantry. Each item shows what's left
/// afterwards; anything we can't work out (20 g from "1 pack") is left alone
/// until the person says otherwise.
struct CookedItSheet: View {
    /// When it was cooked: the planned day, or a date the person picks (unplanned meals, LARD-70).
    enum When: Equatable {
        case planned(Date)
        case pick
    }

    struct Confirmation {
        var changes: [PantryChange]
        var date: Date
        var logIt: Bool
        /// How many servings the person ate.
        var portions: Double = 1
        /// Staples the person said are running low (LARD-140).
        var low: [PantryItem] = []
    }

    let when: When
    /// Claude's estimate for a serving. With one, the meal can go in the food log.
    let kcalPerServing: Int?
    private var canLog: Bool { (kcalPerServing ?? 0) > 0 }
    var onConfirm: (Confirmation) -> Void

    @State private var changes: [PantryChange]
    @State private var date: Date
    /// On unless the person turns it off (LARD-86): what you cook and eat counts for the day.
    @AppStorage(CookedItSheet.logKey) private var logIt = true
    @State private var portions = 1.0
    /// The spice rack items the recipe used: "Anything running low?" (LARD-140). Never deducted.
    let staples: [PantryItem]
    @State private var low: Set<PantryItem.ID> = []
    static let logKey = "cooked.logIt"
    @Environment(\.dismiss) private var dismiss

    init(changes: [PantryChange], when: When = .planned(.now), kcalPerServing: Int? = nil,
         staples: [PantryItem] = [], onConfirm: @escaping (Confirmation) -> Void) {
        _changes = State(initialValue: changes)
        self.staples = staples
        self.when = when
        self.kcalPerServing = kcalPerServing
        self.onConfirm = onConfirm
        if case .planned(let day) = when, !Calendar.current.isDateInToday(day) {
            _date = State(initialValue: day)
        } else {
            _date = State(initialValue: .now)
        }
    }

    private var isEarlierDay: Bool { !Calendar.current.isDateInToday(date) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch when {
                    case .pick:
                        DatePicker("When", selection: $date, in: BackdatedCooking.allowedDates(),
                                   displayedComponents: .date)
                            .frame(minHeight: 44)
                    case .planned:
                        LabeledContent("When", value: Calendar.current.isDateInToday(date)
                                       ? "Today" : date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .frame(minHeight: 44)
                    }
                    if canLog {
                        Toggle(isEarlierDay ? "Add to my calories for that day" : "Add to my calories today",
                               isOn: $logIt)
                            .frame(minHeight: 44)
                        if logIt, let kcal = kcalPerServing {
                            Stepper(value: $portions, in: 0.5...4, step: 0.5) {
                                LabeledContent("I had \(portions.formatted()) serving\(portions == 1 ? "" : "s")",
                                               value: "~\(Int((Double(kcal) * portions).rounded()).formatted()) kcal")
                            }
                            .frame(minHeight: 44)
                        }
                    }
                } footer: {
                    if canLog {
                        Text("Calories and macros are Claude's estimate. Only in your own food log; your calorie target doesn't change.")
                            .foregroundStyle(.muted)
                    }
                }
                .listRowBackground(Color.surface)

                if changes.isEmpty {
                    Section {
                        Text("Nothing in this recipe is in your larder, so nothing will change.")
                            .foregroundStyle(.muted)
                    }
                    .listRowBackground(Color.surface)
                } else {
                    Section {
                        ForEach($changes) { $change in
                            ChangeRow(change: $change)
                        }
                    } footer: {
                        Text("Tap an item to say how much is left: all used, about half, or type the amount.")
                            .foregroundStyle(.muted)
                    }
                    .listRowBackground(Color.surface)
                }

                if !staples.isEmpty {
                    Section {
                        FlowLayout(spacing: 8) {
                            ForEach(staples) { item in lowChip(item) }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        Text("Anything running low?")
                            .font(.dm(.subheadline).weight(.semibold))
                            .foregroundStyle(.ink)
                            .textCase(nil)
                    } footer: {
                        Text("Tap any that are getting low. Staples are never taken off by amount.")
                            .foregroundStyle(.muted)
                    }
                    .listRowBackground(Color.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Cooked it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(changes.isEmpty ? "Mark cooked" : "Update larder") {
                        onConfirm(Confirmation(changes: changes, date: date, logIt: canLog && logIt, portions: portions,
                                               low: staples.filter { low.contains($0.id) }))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(.accent)
        .presentationDetents([.medium, .large])
    }

    private func lowChip(_ item: PantryItem) -> some View {
        let on = low.contains(item.id)
        return Button {
            if on { low.remove(item.id) } else { low.insert(item.id) }
            Feedback.play(.tap)
        } label: {
            Label(item.name, systemImage: on ? "checkmark" : "plus")
                .font(.dm(.subheadline).weight(.semibold))
                .foregroundStyle(on ? Color.warntext : Color.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(on ? Color.warntint : Color.surface, in: .capsule)
                .overlay(Capsule().strokeBorder(on ? Color.warntext : Color.linestrong, lineWidth: StyleC.border))
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name) running low")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

struct ChangeRow: View {
    @Binding var change: PantryChange
    @State private var typing = false
    @State private var typed = ""

    var body: some View {
        Menu {
            Picker("After cooking", selection: $change.action) {
                ForEach(change.options, id: \.action) { option in
                    Text(option.label).tag(option.action)
                }
                // A typed amount that isn't one of the choices still shows as picked.
                if case .reduce(let left) = change.action, !change.options.contains(where: { $0.action == change.action }) {
                    Text("\(change.text(left)) left").tag(change.action)
                }
            }
            Button("Enter what's left…", systemImage: "pencil") {
                typed = ""
                typing = true
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.item.name)
                        .multilineTextAlignment(.leading)
                        .font(.dm(.subheadline).weight(.medium))
                        .foregroundStyle(.ink)
                    Text(detail)
                        .font(.dm(.caption))
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(change.needsCheck && change.action == .keep ? Color.warntext : Color.muted)
                }
                Spacer(minLength: 8)
                Text(outcome)
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(outcomeColour)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(outcomeBackground, in: .rect(cornerRadius: 8))
            }
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .accessibilityHint("Choose what's left after cooking")
        .alert("How much \(change.item.name.lowercased()) is left?", isPresented: $typing) {
            TextField(change.item.unit.rawValue, text: $typed).keyboardType(.decimalPad)
            Button("Save") {
                if let value = Double(typed.replacingOccurrences(of: ",", with: ".")) { change.action = change.action(left: value) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You had \(change.item.quantityText). Enter what's left, in \(unitName).")
        }
    }

    private var unitName: String {
        switch change.item.unit {
        case .count: "items"
        case .pack: "packs"
        case .portion: "portions"
        default: change.item.unit.rawValue
        }
    }

    private var detail: String {
        let had = "You had \(change.item.quantityText), recipe used \(change.usedText)"
        return change.needsCheck && change.action == .keep ? had + ". Check this one." : had
    }

    private var outcome: String {
        switch change.action {
        case .useUp: "All used"
        case .reduce(let left): "\(amount(left)) left"
        case .keep: "No change"
        }
    }

    private var outcomeColour: Color {
        switch change.action {
        case .useUp: .dangertext
        case .reduce: .accenttext
        case .keep: .muted
        }
    }

    private var outcomeBackground: Color {
        switch change.action {
        case .useUp: .dangertint
        case .reduce: .accenttint
        case .keep: .seg
        }
    }

    private func amount(_ quantity: Double) -> String { change.text(quantity) }
}

#Preview("Cooked it · light") {
    CookedItSheet(changes: PantryDeduction.changes(for: Recipe.samples[0].ingredients, pantry: PantryItem.samples)) { _ in }
        .preferredColorScheme(.light)
}

#Preview("Cooked it · dark") {
    CookedItSheet(changes: PantryDeduction.changes(for: Recipe.samples[0].ingredients, pantry: PantryItem.samples)) { _ in }
        .preferredColorScheme(.dark)
}

#Preview("Cooked it · unplanned, earlier day · dark") {
    CookedItSheet(changes: PantryDeduction.changes(for: Recipe.samples[0].ingredients, pantry: PantryItem.samples),
                  when: .pick, kcalPerServing: 650) { _ in }
        .preferredColorScheme(.dark)
}

