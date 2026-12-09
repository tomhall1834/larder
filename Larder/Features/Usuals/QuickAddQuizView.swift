import SwiftData
import SwiftUI

/// The quick-add quiz (LARD-114): how you take tea and coffee, then tick what you have most
/// weeks. Each one becomes a one-tap usual on Today's Snacks & drinks card.
struct QuickAddQuizView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query private var usuals: [Usual]

    @State private var milk = QuickAdd.Milk.semiSkimmed
    @State private var sugars = 0
    @State private var picked: Set<String> = []
    @State private var foods: [String: CoFIDFood] = [:]

    private var pickedItems: [QuickAdd.Item] {
        QuickAdd.categories.flatMap(\.items).filter { picked.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Tick what you have most weeks. Each one becomes a button on Today, so logging it is one tap.")
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink2)
                    drinkChoices
                    if sizeClass == .regular {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(alignment: .leading, spacing: 18) { categories(true) }
                            VStack(alignment: .leading, spacing: 18) { categories(false) }
                        }
                    } else {
                        categories(nil)
                    }
                    Text("Calories are for a typical portion, from the UK CoFID tables. You can change any of them in Your usuals. Not here? Log it once with search, a barcode or a photo, and it's saved too.")
                        .font(.dm(.footnote))
                        .foregroundStyle(.muted)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(Color.bg)
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { addButton }
            .task { foods = await CoFIDDatabase.shared.foods(codes: QuickAdd.allCodes) }
        }
    }

    private var drinkChoices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HOW DO YOU TAKE TEA AND COFFEE?")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            FlowLayout(spacing: 6) {
                ForEach(QuickAdd.Milk.allCases) { option in
                    choiceChip(option.title, selected: milk == option) { milk = option }
                }
            }
            FlowLayout(spacing: 6) {
                ForEach(0..<3) { count in
                    choiceChip(count == 0 ? "No sugar" : count == 1 ? "1 sugar" : "2 sugars", selected: sugars == count) {
                        sugars = count
                    }
                }
            }
            Text("Oat milk isn't in the UK tables. Search \u{201C}oat\u{201D} in Log food to save your brand.")
                .font(.dm(.caption))
                .foregroundStyle(.muted)
        }
        .padding(16)
        .styleCCard(padding: 0)
    }

    /// Nil shows every category; true and false split them into two columns.
    @ViewBuilder
    private func categories(_ evenly: Bool?) -> some View {
        ForEach(Array(QuickAdd.categories.enumerated()), id: \.element.id) { index, category in
            if evenly == nil || index.isMultiple(of: 2) == evenly {
                VStack(alignment: .leading, spacing: 8) {
                    Text(category.title.uppercased())
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.muted)
                    FlowLayout(spacing: 6) {
                        ForEach(category.items) { item in itemChip(item) }
                    }
                }
            }
        }
    }

    private func itemChip(_ item: QuickAdd.Item) -> some View {
        let saved = UsualBook.matching(item.name, in: usuals) != nil
        let selected = saved || picked.contains(item.id)
        let kcal = QuickAdd.nutrition(item, milk: milk, sugars: sugars, foods: foods).roundedKcal
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button {
            if picked.contains(item.id) { picked.remove(item.id) } else { picked.insert(item.id) }
        } label: {
            HStack(spacing: 6) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.dm(.caption).weight(.bold))
                        .foregroundStyle(.accenttext)
                }
                Text(item.name).foregroundStyle(.ink)
                Text(foods.isEmpty ? "…" : "\(kcal)")
                    .font(.dm(.caption).monospacedDigit())
                    .foregroundStyle(.muted)
            }
            .font(.dm(.subheadline))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? Color.accenttint : Color.surface, in: shape)
            .overlay(shape.strokeBorder(selected ? Color.accentline : Color.line))
            .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .disabled(saved)
        .accessibilityLabel("\(item.name), \(item.portion), \(kcal) kcal")
        .accessibilityValue(saved ? "Already saved" : selected ? "Ticked" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choiceChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button(action: action) {
            Text(title)
                .font(.dm(.subheadline).weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.onaccent : Color.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? Color.hero : Color.bg, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var addButton: some View {
        Button(action: save) {
            Text(picked.isEmpty ? "Tick a few to add them" : "Add \(picked.count) to quick add")
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(picked.isEmpty ? Color.muted : Color.onaccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(picked.isEmpty ? Color.seg : Color.accent, in: .rect(cornerRadius: StyleC.radius))
        }
        .buttonStyle(.pressable)
        .disabled(picked.isEmpty || foods.isEmpty)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.bg)
    }

    private func save() {
        QuickAdd.usuals(for: pickedItems, milk: milk, sugars: sugars, foods: foods, existing: usuals)
            .forEach(context.insert)
        do { try context.save() } catch { context.rollback(); return }
        dismiss()
    }
}

#Preview("Quick add · light") {
    QuickAddQuizView()
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Quick add · dark") {
    QuickAddQuizView()
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
