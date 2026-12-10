import SwiftUI

/// Adds an ingredient to a planned meal (Tommy, 10/12). Claude estimates its calories, and the
/// meal's calories a serving go up by that share.
struct AddIngredientSheet: View {
    /// The servings shown on the recipe; the amount is for these.
    let servings: Int
    /// Adds it; returns a message if it couldn't.
    var add: (Ingredient) async -> String?

    enum Unit: String, CaseIterable, Identifiable {
        case g, ml, count, tbsp, tsp
        var id: Self { self }
        var title: String {
            switch self {
            case .g: "g"
            case .ml: "ml"
            case .count: "whole"
            case .tbsp: "tbsp"
            case .tsp: "tsp"
            }
        }
    }

    @State private var name = ""
    @State private var quantity: Double?
    @State private var unit: Unit = .g
    @State private var working = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Grated cheddar", text: $name)
                        .focused($nameFocused)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .frame(minHeight: 44)
                }
                .listRowBackground(Color.surface)

                Section {
                    HStack {
                        TextField("Amount", value: $quantity, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad)
                            .frame(minHeight: 44)
                        Picker("Unit", selection: $unit) {
                            ForEach(Unit.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                    }
                } header: {
                    Text("Amount for \(servings) serving\(servings == 1 ? "" : "s")")
                } footer: {
                    Text(problem ?? "Claude estimates its calories, and the meal's calories a serving change to match.")
                        .foregroundStyle(problem == nil ? .muted : .dangertext)
                }
                .listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Add an ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirm) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Add") { Task { await save() } }
                            .disabled(trimmedName.isEmpty || (quantity ?? 1) <= 0)
                    }
                }
            }
            .onAppear { nameFocused = true }
            .interactiveDismissDisabled(working)
        }
        .tint(.accent)
    }

    private func save() async {
        working = true
        problem = nil
        let ingredient = Ingredient(name: String(trimmedName.prefix(80)), quantity: quantity, unit: unit.rawValue)
        if let message = await add(ingredient) {
            problem = message
            working = false
            Feedback.play(.error)
        } else {
            dismiss()
        }
    }
}

#Preview("Light") {
    AddIngredientSheet(servings: 2) { _ in nil }
}

#Preview("Dark") {
    AddIngredientSheet(servings: 2) { _ in "It wasn't added, because the calories couldn't be worked out." }
        .preferredColorScheme(.dark)
}
