import SwiftUI

/// Pick things from the larder to build meals around (LARD-100): on Plan my week's first page and in
/// both swap sheets. Soonest use-by first; the first dozen show, the rest behind "Show all".
struct LarderChips: View {
    let pantry: [PantryItem]
    let isOn: (String) -> Bool
    let toggle: (String) -> Void
    var collapsedCount = 12

    @State private var showingAll = false

    private var names: [String] { LarderPick.names(pantry) }

    var body: some View {
        let shown = showingAll ? names : Array(names.prefix(collapsedCount))
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 6) {
                ForEach(shown, id: \.self) { name in
                    let on = isOn(name)
                    Button {
                        toggle(name)
                        Feedback.play(.tick)
                    } label: {
                        HStack(spacing: 4) {
                            if on { Image(systemName: "checkmark").font(.dm(.caption).weight(.bold)) }
                            Text(name)
                        }
                        .font(.dm(.subheadline))
                        .foregroundStyle(on ? Color.onaccent : Color.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 40)
                        .background(on ? Color.accent : Color.surface, in: .capsule)
                        .overlay { if !on { Capsule().stroke(Color.line, lineWidth: 1) } }
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if names.count > collapsedCount {
                Button(showingAll ? "Show fewer" : "Show all \(names.count)") {
                    withLarderAnimation { showingAll.toggle() }
                }
                .font(.dm(.subheadline).weight(.semibold))
                .frame(minHeight: 44)
            }
        }
    }
}

/// What "use from the larder" means for meals. Pure, so it's tested.
enum LarderPick {
    /// Larder names, soonest use-by first, each once.
    static func names(_ pantry: [PantryItem]) -> [String] {
        var seen = Set<String>()
        return PantrySorting.sorted(pantry).map(\.name).filter { seen.insert(WeekGuide.key($0)).inserted }
    }

    /// What's asked of Claude for picked items.
    static func wish(_ names: [String]) -> String {
        "A meal that uses " + names.map { $0.lowercased() }.formatted(.list(type: .and)) + " from my kitchen"
    }

    /// Whether a meal uses every picked item.
    static func uses(_ recipe: Recipe, all names: [String], pantry: [PantryItem]) -> Bool {
        let items = pantry.filter { item in names.contains { WeekGuide.same($0, item.name) } }
        return names.allSatisfy { name in
            let matching = items.filter { WeekGuide.same(name, $0.name) }
            if recipe.isOutline { return matching.contains { (recipe.usesPantryIDs ?? []).contains($0.id) } }
            return recipe.ingredients.contains { RecipeMatching.match($0, in: matching) != nil }
        }
    }
}
