import SwiftUI

/// One planned batch: when and where, what it needs, how to make it, and Made it.
struct BatchView: View {
    let batchID: Batch.ID
    var onMade: (MadeBatch) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var making = false
    @State private var confirmingRemove = false
    @State private var problem: String?
    /// Keeps the screen on while cooking, as on a recipe (Tommy, 09/12).
    @State private var awake = ScreenAwake()
    @AppStorage(WeightSystem.defaultsKey) private var system: WeightSystem = .metric

    private var batch: Batch? { store.batches.first { $0.id == batchID } }

    var body: some View {
        NavigationStack {
            Group {
                if let batch {
                    content(batch)
                } else {
                    ContentUnavailableView("This batch has gone", systemImage: "tray")
                }
            }
            .background(Color.bg)
            .navigationBarTitleDisplayMode(.inline)
            .keepsScreenAwake(awake)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Remove batch", systemImage: "trash", role: .destructive) { confirmingRemove = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
            .confirmationDialog("Remove this batch?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    do {
                        try store.removeBatch(batchID)
                        _ = try? store.updateShoppingFromPlan()
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }
            } message: {
                Text("It comes off the plan and its ingredients come off the shopping list. Anything already made stays in the larder.")
            }
            .alert("Couldn't change the batch", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(isPresented: $making) {
                if let batch {
                    MadeItSheet(batch: batch) { result in
                        onMade(result)
                        dismiss()
                    }
                }
            }
        }
    }

    private func content(_ batch: Batch) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(batch.title)
                        .font(.larderTitle)
                        .foregroundStyle(.ink)
                    if let pitch = batch.recipe?.pitch {
                        Text(pitch).font(.dm(.subheadline)).foregroundStyle(.ink2)
                    }
                    Text([batch.recipe?.timeAndKcal.map { $0 + " a portion" }, "Makes \(batch.portions)"]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.dm(.caption))
                        .foregroundStyle(.muted)
                }
                RecipeControls(awake: awake)
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 16) { when(batch); ingredients(batch) }
                        method(batch)
                    }
                } else {
                    when(batch)
                    ingredients(batch)
                    method(batch)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) {
            if !batch.isMade {
                Button { making = true } label: {
                    Label("Made it", systemImage: "checkmark")
                        .font(.dm(.body).weight(.semibold))
                        .foregroundStyle(Color.onaccent)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                }
                .buttonStyle(.pressable)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color.bg)
            }
        }
    }

    private func when(_ batch: Batch) -> some View {
        VStack(spacing: 0) {
            DatePicker("Making it on", selection: Binding(get: { batch.day }, set: { update(batch, day: $0) }),
                       displayedComponents: .date)
                .frame(minHeight: 48)
            Divider().overlay(Color.linesoft)
            HStack {
                Text("Keep it in")
                Spacer()
                Picker("Keep it in", selection: Binding(get: { batch.location }, set: { update(batch, location: $0) })) {
                    ForEach(StorageLocation.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
            }
            .frame(minHeight: 48)
        }
        .padding(.horizontal, 14)
        .styleCCard(padding: 0)
        .disabled(batch.isMade)
    }

    private func ingredients(_ batch: Batch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("INGREDIENTS")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(spacing: 0) {
                ForEach(Array((batch.recipe?.ingredients ?? []).enumerated()), id: \.offset) { index, ingredient in
                    if index > 0 { Divider().overlay(Color.linesoft) }
                    let status = RecipeMatching.status(of: ingredient, in: store.pantry)
                    HStack(spacing: 10) {
                        Image(systemName: symbol(status))
                            .foregroundStyle(colour(status))
                            .accessibilityHidden(true)
                        Text(ingredient.recipeText(system))
                            .font(.dm(.subheadline))
                            .foregroundStyle(.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(label(status))
                            .font(.dm(.caption))
                            .foregroundStyle(.muted)
                    }
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 14)
            .styleCCard(padding: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func method(_ batch: Batch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("METHOD")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array((batch.recipe?.method ?? []).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.dm(.subheadline).weight(.bold).monospacedDigit())
                            .foregroundStyle(.accenttext)
                        Text(step)
                            .font(.dm(.subheadline))
                            .foregroundStyle(.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard(padding: 0)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func symbol(_ status: IngredientStatus) -> String {
        switch status {
        case .have: "checkmark.circle.fill"
        case .staple: "circle.dashed"
        case .buy: "cart"
        }
    }

    private func colour(_ status: IngredientStatus) -> Color {
        switch status {
        case .have: .accenttext
        case .staple: .muted
        case .buy: .warntext
        }
    }

    private func label(_ status: IngredientStatus) -> String {
        switch status {
        case .have: "In the larder"
        case .staple: "Cupboard staple"
        case .buy: "On the list"
        }
    }

    private func update(_ batch: Batch, day: Date? = nil, location: StorageLocation? = nil) {
        do {
            try store.updateBatch(batch.id, day: day ?? batch.day, location: location ?? batch.location)
            _ = try? store.updateShoppingFromPlan()
        } catch { problem = error.localizedDescription }
    }
}

/// "Made it": how much it made, where it's going, when to eat it by, and what it used up.
struct MadeItSheet: View {
    let batch: Batch
    var onDone: (MadeBatch) -> Void

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var portions: Double
    @State private var location: StorageLocation
    @State private var useBy: Date
    @State private var changes: [PantryChange] = []
    @State private var problem: String?

    init(batch: Batch, onDone: @escaping (MadeBatch) -> Void) {
        self.batch = batch
        self.onDone = onDone
        _portions = State(initialValue: Double(batch.portions))
        _location = State(initialValue: batch.location)
        _useBy = State(initialValue: Batches.suggestedUseBy(batch.location, madeOn: .now))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper("\(portions.formatted()) portion\(portions == 1 ? "" : "s")", value: $portions, in: 1...48)
                    Picker("Keep it in", selection: $location) {
                        ForEach(StorageLocation.allCases) { Text($0.title).tag($0) }
                    }
                    DatePicker(location == .freezer ? "Best by" : "Use by", selection: $useBy, displayedComponents: .date)
                } header: {
                    Text("Into the larder")
                } footer: {
                    Text(location == .freezer
                         ? "Frozen food stays safe; after about 3 months it starts to lose flavour."
                         : location == .fridge ? "Cooked food keeps about 2 days in the fridge." : "Homemade bread keeps about 4 days.")
                }
                if !changes.isEmpty {
                    Section("Used from the larder") {
                        ForEach($changes) { $change in ChangeRow(change: $change) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Made \(batch.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) { Button("Done", action: save) }
            }
            .onChange(of: location) { _, value in useBy = Batches.suggestedUseBy(value, madeOn: .now) }
            .onAppear {
                if changes.isEmpty, let recipe = batch.recipe {
                    changes = PantryDeduction.changes(for: recipe.ingredients, pantry: store.pantry)
                }
            }
            .alert("Couldn't save that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
        }
        .tint(.accent)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let before = changes.map(\.item)
        let item = Batches.pantryItem(for: batch, portions: portions, location: location, useBy: useBy)
        do {
            try store.madeBatch(batch.id, changes: changes, item: item)
            _ = try? store.updateShoppingFromPlan()
            dismiss()
            onDone(MadeBatch(batchID: batch.id, item: item, before: before))
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// "Plan it": a made batch into a meal, e.g. soup from the freezer for Thursday's lunch.
struct PlanBatchMealSheet: View {
    let item: PantryItem
    let batch: Batch?

    @Environment(HouseholdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var slot = MealSlot.lunch
    @State private var servings = 2
    @State private var problem: String?

    var body: some View {
        let current = PlanMoves.entry(store.plan, day: day, slot: slot)
        NavigationStack {
            Form {
                Section {
                    Picker("Day", selection: $day) {
                        ForEach(WeekPlan.days(), id: \.self) { day in
                            Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(Locale(identifier: "en_GB"))))
                                .tag(day)
                        }
                    }
                    Picker("Meal", selection: $slot) {
                        ForEach(MealSlot.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Stepper("\(servings) portion\(servings == 1 ? "" : "s")", value: $servings,
                            in: 1...max(1, Int(item.quantity.rounded(.down))))
                } footer: {
                    if let current, current.cookedAt == nil {
                        Text("Replaces \(current.title).")
                    } else {
                        Text("\(item.quantityText) in the \(item.location.title.lowercased()). Log it takes the portions out.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("Plan \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirm) { Button("Add", action: add) }
            }
            .alert("Couldn't plan that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") {}
            } message: {
                Text(problem ?? "")
            }
        }
        .tint(.accent)
        .presentationDetents([.medium])
    }

    private func add() {
        do {
            try store.addToPlan(Batches.mealRecipe(from: item, batch: batch, servings: servings), on: day, slot: slot)
            _ = try? store.updateShoppingFromPlan()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
