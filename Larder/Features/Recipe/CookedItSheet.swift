import SwiftUI

/// Confirms what "Cooked it" takes off the pantry. Each item shows what's left
/// afterwards; anything we can't work out (20 g from "1 pack") is left alone
/// until the person says otherwise.
struct CookedItSheet: View {
    var onConfirm: ([PantryChange]) -> Void

    @State private var changes: [PantryChange]
    @Environment(\.dismiss) private var dismiss

    init(changes: [PantryChange], onConfirm: @escaping ([PantryChange]) -> Void) {
        _changes = State(initialValue: changes)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            List {
                if changes.isEmpty {
                    Section {
                        Text("Nothing in this recipe is in your pantry, so nothing will change.")
                            .foregroundStyle(.muted)
                    }
                    .listRowBackground(Color.surface)
                } else {
                    Section {
                        ForEach($changes) { $change in
                            ChangeRow(change: $change)
                        }
                    } footer: {
                        Text("Tap an item to change it. Anything you didn't use stays as it is.")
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
                    Button(changes.isEmpty ? "Mark cooked" : "Update pantry") {
                        onConfirm(changes)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(.accent)
        .presentationDetents([.medium, .large])
    }
}

private struct ChangeRow: View {
    @Binding var change: PantryChange

    var body: some View {
        Menu {
            Picker("After cooking", selection: $change.action) {
                Text("Used it all").tag(PantryChange.Action.useUp)
                if case .reduce(let left) = change.suggested {
                    Text("\(amount(left)) left").tag(change.suggested)
                }
                Text("Leave it as it is").tag(PantryChange.Action.keep)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.item.name)
                        .multilineTextAlignment(.leading)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.ink)
                    Text(detail)
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(change.needsCheck && change.action == .keep ? Color.warntext : Color.muted)
                }
                Spacer(minLength: 8)
                Text(outcome)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(outcomeColour)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(outcomeBackground, in: .rect(cornerRadius: 8))
            }
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .accessibilityHint("Choose what's left after cooking")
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

    private func amount(_ quantity: Double) -> String {
        var item = change.item
        item.quantity = quantity
        return item.quantityText
    }
}

#Preview("Cooked it · light") {
    CookedItSheet(changes: PantryDeduction.changes(for: Recipe.samples[0].ingredients, pantry: PantryItem.samples)) { _ in }
        .preferredColorScheme(.light)
}

#Preview("Cooked it · dark") {
    CookedItSheet(changes: PantryDeduction.changes(for: Recipe.samples[0].ingredients, pantry: PantryItem.samples)) { _ in }
        .preferredColorScheme(.dark)
}
