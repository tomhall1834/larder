import SwiftUI

/// Prep & bake on the Week tab (Tommy, 07/12): batches planned for the coming days, and batches
/// already made and sitting in the larder, which can be dropped into a meal.
struct PrepBakeCard: View {
    @Environment(HouseholdStore.self) private var store
    @State private var planning = false
    @State private var opened: Batch?
    @State private var planningMeal: PantryItem?
    /// Just made, for a few seconds' Undo.
    @State private var made: MadeBatch?
    @State private var problem: String?

    private var upcoming: [Batch] { Batches.upcoming(store.batches) }
    private var inLarder: [(item: PantryItem, batch: Batch?)] { Batches.inLarder(store.pantry, batches: store.batches) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PREP & BAKE")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 0) {
                if upcoming.isEmpty && inLarder.isEmpty {
                    Text("Plan a loaf, a pot of soup or a tray bake. What it needs goes on the shopping list, and once it's made it's in the larder for your meals.")
                        .font(.subheadline)
                        .foregroundStyle(.ink2)
                        .padding(.vertical, 12)
                }
                ForEach(upcoming) { batch in
                    batchRow(batch)
                    Divider().overlay(Color.linesoft)
                }
                if !inLarder.isEmpty {
                    Text("MADE AND READY")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.muted)
                        .padding(.top, 12)
                    ForEach(inLarder, id: \.item.id) { entry in
                        larderRow(entry.item)
                        Divider().overlay(Color.linesoft)
                    }
                }
                if let made { undoLine(made) }
                Button { planning = true } label: {
                    Label("Plan a batch", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .background(Color.surface, in: .rect(cornerRadius: 16))
        }
        .sheet(isPresented: $planning) { PlanBatchSheet() }
        .sheet(item: $opened) { batch in
            BatchView(batchID: batch.id) { result in withLarderAnimation { made = result } }
        }
        .sheet(item: $planningMeal) { item in
            PlanBatchMealSheet(item: item, batch: inLarder.first { $0.item.id == item.id }?.batch)
        }
        .alert("Couldn't undo that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func batchRow(_ batch: Batch) -> some View {
        Button { opened = batch } label: {
            HStack(spacing: 12) {
                icon(Batches.suggestedLocation(for: batch.title) == .cupboard ? "oven" : "frying.pan", tint: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(batch.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.ink)
                    Text(Batches.line(batch))
                        .font(.caption)
                        .foregroundStyle(.muted)
                    if let recipe = batch.recipe {
                        Text(RecipeMatching.needLine(recipe.ingredients, in: store.pantry))
                            .font(.caption)
                            .foregroundStyle(.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.muted)
            }
            .frame(minHeight: 56)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the recipe and Made it")
    }

    private func larderRow(_ item: PantryItem) -> some View {
        HStack(spacing: 12) {
            icon(item.location == .freezer ? "snowflake" : item.location == .fridge ? "refrigerator" : "cabinet", tint: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.ink)
                Text([item.quantityText, item.location.title,
                      item.useBy.map { "\(item.location == .freezer ? "best by" : "use by") \($0.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB"))))" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Plan it") { planningMeal = item }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.accenttext)
                .frame(minWidth: 44, minHeight: 44)
                .buttonStyle(.plain)
                .accessibilityLabel("Plan \(item.name) for a meal")
        }
        .frame(minHeight: 56)
        .padding(.vertical, 6)
    }

    private func icon(_ name: String, tint: Bool) -> some View {
        Image(systemName: name)
            .font(.subheadline)
            .foregroundStyle(tint ? Color.accenttext : Color.info)
            .frame(width: 36, height: 36)
            .background(tint ? Color.accenttint : Color.infotint, in: .rect(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func undoLine(_ made: MadeBatch) -> some View {
        HStack {
            Text("\(made.item.name) is in the \(made.item.location.title.lowercased()).")
                .font(.subheadline)
                .foregroundStyle(.ink)
            Spacer()
            Button("Undo") {
                withLarderAnimation { self.made = nil }
                do { try store.unmakeBatch(made.batchID, item: made.item.id, restoring: made.before) }
                catch { problem = error.localizedDescription }
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .background(Color.accenttint, in: .rect(cornerRadius: 12))
        .padding(.vertical, 8)
        .task(id: made.item.id) {
            try? await Task.sleep(for: .seconds(10))
            if self.made?.item.id == made.item.id { withLarderAnimation { self.made = nil } }
        }
    }
}

/// What "Made it" changed, so it can be undone.
struct MadeBatch: Equatable {
    var batchID: Batch.ID
    var item: PantryItem
    var before: [PantryItem]
}

#Preview("Prep & bake · light") {
    ScrollView { PrepBakeCard().padding() }
        .background(Color.bg)
        .environment(HouseholdStore.preview(withBatches: true))
        .preferredColorScheme(.light)
}

#Preview("Prep & bake · dark") {
    ScrollView { PrepBakeCard().padding() }
        .background(Color.bg)
        .environment(HouseholdStore.preview(withBatches: true))
        .preferredColorScheme(.dark)
}
