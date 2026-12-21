import SwiftData
import SwiftUI

/// One recipe: what you have and what to buy, the method, and "Cooked it".
/// Unfolded, ingredients and method sit side by side.
struct RecipeView: View {
    let route: RecipeRoute

    @Environment(HouseholdStore.self) private var store
    @Environment(\.modelContext) private var privateContext
    @Environment(HealthModel.self) private var health
    @Environment(IdeasModel.self) private var ideasModel
    @Environment(MealSwapModel.self) private var swapModel
    @Environment(\.tabBarsHeight) private var barsHeight
    @Environment(\.dismiss) private var dismiss
    /// The full recipe, once fetched for a short idea (LARD-72).
    @State private var full: Recipe?
    @State private var detailError: String?
    @State private var lastCook: CookedRecord?
    /// Bumped after an undo so the cooked bar re-reads the saved records.
    @State private var recordsVersion = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var servings: Int
    @State private var cooking: CookingSheetItem?
    @State private var swapping: PlanTarget?
    /// The planned meal shown; a swap moves it to the new meal (Tommy, 09/12).
    @State private var planEntryID: PlanEntry.ID?
    @State private var message: String?
    /// Keeps the screen on while cooking (LARD-77).
    @State private var awake = ScreenAwake()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bumped on "Cooked it" for the small celebration (LARD-81).
    @State private var celebrate = 0
    /// Leaving ingredients out and adding them, for a planned meal (Tommy, 10/12).
    @State private var editingIngredients = false
    @State private var changingIngredient: Ingredient.ID?
    @State private var addingIngredient = false
    @State private var addingToWeek = false
    private let estimator: any IngredientNutritionService = ClaudeIngredientNutritionService.current

    init(route: RecipeRoute) {
        self.route = route
        _servings = State(initialValue: route.recipe.servings)
        _planEntryID = State(initialValue: route.planEntry)
    }

    private var entry: PlanEntry? { planEntryID.flatMap { id in store.plan.first { $0.id == id } } }
    private var recipe: Recipe { entry?.recipe ?? full ?? route.recipe }
    private var ingredients: [Ingredient] { recipe.ingredients(forServings: servings) }
    /// The recipe at the servings shown, for planning it.
    private var plannable: Recipe {
        var copy = recipe
        copy.ingredients = ingredients
        copy.servings = servings
        return copy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                RecipeControls(awake: awake)
                if recipe.isOutline {
                    writingRecipe
                } else if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 16) {
                        ingredientList.frame(maxWidth: .infinity)
                        methodList.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    ingredientList
                    methodList
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        // The quick actions and tab bar are drawn over the tab, and a pushed page doesn't get their
        // inset, so the cooked bar sits above them and the method's last steps scroll clear of both
        // (Tommy, 09/12).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                TimerTray()
                if !recipe.isOutline { cookedBar.dynamicTypeSize(...DynamicTypeSize.accessibility1) }
            }
            .padding(.bottom, barsHeight)
        }
        .task {
            await loadFullRecipe()
            // "Cooked it" on Today's dinner card lands here with the sheet up (LARD-137).
            if route.startCooking, entry?.cookedAt == nil, !recipe.isOutline, cooking == nil {
                cooking = CookingSheetItem(changes: PantryDeduction.changes(for: ingredients, pantry: store.pantry))
            }
        }
        .background(Color.bg)
        .navigationTitle(entry.map { "\($0.day.formatted(.dateTime.weekday(.wide))) \($0.slot.singular)" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .keepsScreenAwake(awake)
        .toolbar {
            // Save to the shared recipe book (Tommy, 14/12).
            ToolbarItem(placement: .primaryAction) {
                let saved = store.isSaved(recipe.title)
                Button {
                    withLarderAnimation { try? store.toggleSaved(recipe) }
                    Feedback.play(.success)
                } label: {
                    Label(saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark")
                }
                .accessibilityLabel(saved ? "Saved in the recipe book" : "Save to the recipe book")
                .accessibilityHint(saved ? "Takes it out of Saved" : "Keeps it in the recipe book for both of you")
            }
            if let entry {
                ToolbarItem(placement: .primaryAction) {
                    // Swap, or take it out of the plan (Tommy, 09/12).
                    Menu("Change") {
                        Button("Swap for another meal", systemImage: "arrow.triangle.2.circlepath") {
                            swapping = PlanTarget(day: entry.day, slot: entry.slot)
                        }
                        Button("Remove from plan", systemImage: "trash", role: .destructive) { removeFromPlan(entry) }
                    }
                    .accessibilityHint("Swap this meal or remove it from the plan")
                }
            }
        }
        // Swaps straight away (LARD-88), and this page shows the new meal, its recipe filling in
        // as Claude writes it (Tommy, 09/12). If the meal has gone from the plan, go back.
        .sheet(item: $swapping, onDismiss: {
            if planEntryID != nil, entry == nil { dismiss() }
        }) { target in
            MealSwapSheet(target: target, current: entry) { swapped in
                planEntryID = swapped.id
                full = nil
                detailError = nil
                if let recipe = swapped.recipe { servings = recipe.servings }
            }
        }
        .task(id: planEntryID) { if planEntryID != route.planEntry { await loadFullRecipe() } }
        // If the background write stopped without a recipe, this page asks for it itself.
        .onChange(of: swapModel.writing.contains(recipe.id)) { _, writing in
            if !writing, recipe.isOutline { Task { await loadFullRecipe() } }
        }
        .sheet(isPresented: $addingToWeek) {
            AddToWeekSheet(recipe: plannable) { text in message = text }
        }
        .sheet(item: $cooking) { item in
            CookedItSheet(changes: item.changes,
                          when: entry.map { .planned($0.day) } ?? .pick,
                          kcalPerServing: recipe.kcalPerServing,
                          staples: SpiceRack.used(ingredients, pantry: store.pantry)) { confirmed in
                cooked(confirmed)
            }
        }
        .alert(message ?? "", isPresented: .constant(message != nil)) {
            if let lastCook {
                Button("Undo") { undo(lastCook) }
            }
            Button("OK") { message = nil; lastCook = nil }
        }
    }

    private func removeFromPlan(_ entry: PlanEntry) {
        do {
            try withLarderAnimation { try store.removePlanEntry(entry.id) }
            _ = try? store.updateShoppingFromPlan()
            Feedback.play(.move)
            dismiss()
        } catch {
            Feedback.play(.error)
            message = "Your plan wasn't changed. Please try again."
        }
    }

    /// Applies a confirmed "Cooked it", on the day it was cooked (LARD-70), and keeps what's
    /// needed to undo it: the pantry items as they were, and any food log entry it made.
    private func cooked(_ confirmed: CookedItSheet.Confirmation) {
        let slot = entry?.slot ?? .dinner
        let cookedAt = BackdatedCooking.mealTime(on: confirmed.date, slot: slot)
        do {
            try withLarderAnimation {
                try store.cooked(changes: confirmed.changes, planEntry: entry?.id, now: cookedAt)
            }
        } catch {
            Feedback.play(.error)
            message = "Your larder wasn't changed. Please try again."
            return
        }
        // Staples marked low in the sheet (LARD-140); they aren't part of the undo.
        for item in confirmed.low where item.staple == .have { try? store.setStaple(item.name, .low) }
        Feedback.play(.cooked)
        celebrate += 1
        saveAsUsual(recipe)
        var logged = 0
        var record = CookedRecord(planEntry: entry?.id,
                                  before: confirmed.changes.filter { $0.action != .keep }.map(\.item))
        if confirmed.logIt, let log = BackdatedCooking.logEntry(for: recipe, slot: slot, at: cookedAt, portions: confirmed.portions) {
            logged = log.kcal
            privateContext.insert(log)
            if (try? privateContext.save()) != nil {
                record.logHealthIDs = [log.healthID]
                Task { _ = await health.save(log) }
            }
        }
        CookedRecords.shared.add(record)
        lastCook = record
        let taken = record.before.count
        let day = Calendar.current.isDateInToday(cookedAt) ? "" : " for \(cookedAt.formatted(.dateTime.weekday(.wide)))"
        let text = (taken == 0 ? "Logged\(day)." : "Updated \(taken) item\(taken == 1 ? "" : "s") in the larder\(day).")
            + (record.logHealthIDs.isEmpty ? "" : " Added ~\(logged.formatted()) kcal to your food\(day.isEmpty ? " today" : day).")
            + (entry == nil ? "" : " How was it? You can rate it below.")
        // Let the celebration play before the alert covers it.
        Task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(900)) }
            message = text
        }
    }

    /// Puts the pantry back, un-marks the meal, and removes the food log entry it made.
    private func undo(_ record: CookedRecord) {
        do {
            try store.uncook(planEntry: record.planEntry, restoring: record.before)
        } catch {
            message = "It wasn't undone. Please try again."
            return
        }
        if !record.logHealthIDs.isEmpty {
            let ids = record.logHealthIDs
            let entries = (try? privateContext.fetch(FetchDescriptor<FoodLogEntry>(predicate: #Predicate { ids.contains($0.healthID) }))) ?? []
            entries.forEach(privateContext.delete)
            try? privateContext.save()
            Task { for id in ids { await health.remove(healthID: id) } }
        }
        CookedRecords.shared.remove(record.id)
        recordsVersion += 1
        lastCook = nil
        message = nil
    }

    /// Cooked recipes become usuals (one portion), so they can be logged in one tap.
    /// Usuals are private, so this goes to this person's own store, not the household's.
    private func saveAsUsual(_ recipe: Recipe) {
        let usuals = (try? privateContext.fetch(FetchDescriptor<Usual>())) ?? []
        if let usual = UsualBook.save(recipe: recipe, into: usuals) { privateContext.insert(usual) }
        try? privateContext.save()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(recipe.title)
                .font(.serif(.title))
                .foregroundStyle(.ink)
            if let pitch = recipe.pitch {
                Text(pitch)
                    .font(.dm(.subheadline))
                    .foregroundStyle(.ink2)
            }
            HStack(spacing: 8) {
                if let minutes = recipe.minutes { tag("\(minutes) min") }
                if let kcal = recipe.kcalPerServing {
                    tag("~\(kcal) kcal a serving")
                        .accessibilityLabel("About \(kcal) calories a serving, estimated")
                }
                Spacer(minLength: 0)
                servingsStepper
            }
            if let macros = recipe.macrosText {
                Text(macros + " a serving")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.muted)
                    .accessibilityLabel(macros.replacingOccurrences(of: "~", with: "About ") + " a serving, estimated")
            }
        }
    }

    /// Fetches the ingredients and method for a short idea, once (the ideas model saves it).
    private func loadFullRecipe() async {
        guard recipe.isOutline else { return }
        // A swapped-in idea is already being written in the background (MealSwapModel).
        guard !swapModel.writing.contains(recipe.id) else { return }
        detailError = nil
        do throws(MealIdeasError) {
            var loaded = try await ideasModel.fullRecipe(recipe, pantry: store.pantry)
            // A short idea swapped into the plan (LARD-88): keep the full recipe there too.
            if let planned = entry?.recipe, planned.isOutline {
                loaded.id = planned.id
                try? store.updateRecipe(loaded)
                _ = try? store.updateShoppingFromPlan()
            }
            full = loaded
        } catch {
            detailError = error.message
        }
    }

    /// Shown while Claude writes the full recipe for a short idea, or if that failed.
    @ViewBuilder
    private var writingRecipe: some View {
        if let detailError {
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't get the recipe. \(detailError)")
                    .font(.dm(.subheadline))
                    .foregroundStyle(.dangertext)
                Button("Try again") { Task { await loadFullRecipe() } }
                    .frame(minHeight: 44)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dangertint, in: .rect(cornerRadius: StyleC.radius))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text("Writing the recipe…")
                } icon: {
                    ProgressView().controlSize(.small)
                }
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                ForEach(0..<4, id: \.self) { line in
                    RoundedRectangle(cornerRadius: 6).fill(Color.seg)
                        .frame(height: 14)
                        .padding(.trailing, CGFloat(line % 2 == 0 ? 40 : 100))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .styleCCard(padding: 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Writing the recipe")
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.dm(.subheadline))
            .foregroundStyle(.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.surface, in: .rect(cornerRadius: 8))
    }

    private var servingsStepper: some View {
        HStack(spacing: 2) {
            Button { servings = max(1, servings - 1) } label: {
                Image(systemName: "minus").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(servings <= 1)
            .accessibilityLabel("Fewer servings")
            Text("\(servings)")
                .font(.dm(.body).weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 18)
                .accessibilityLabel("\(servings) servings")
            Button { servings = min(12, servings + 1) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44).contentShape(.rect)
            }
            .disabled(servings >= 12)
            .accessibilityLabel("More servings")
        }
        .foregroundStyle(.ink)
        .buttonStyle(.pressable)
        .styleCCard(padding: 0)
    }

    /// Only a planned meal can be changed: the change is kept with that meal.
    private var canChangeIngredients: Bool { entry?.recipe != nil && !recipe.isOutline }

    private var ingredientList: some View {
        VStack(spacing: 0) {
            if canChangeIngredients {
                HStack {
                    Text("INGREDIENTS")
                        .font(.dm(.caption).weight(.bold))
                        .foregroundStyle(.muted)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(editingIngredients ? "Done" : "Change") {
                        withLarderAnimation { editingIngredients.toggle() }
                    }
                    .font(.dm(.caption).weight(.heavy))
                    .foregroundStyle(.accenttext)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .buttonStyle(.pressable)
                    .accessibilityHint(editingIngredients ? "Finish changing ingredients" : "Leave out or add ingredients for this meal")
                }
            }
            if editingIngredients && canChangeIngredients {
                changingRows
            } else {
                ingredientRows
            }
            if let leftOut = recipe.leftOut, !leftOut.isEmpty, canChangeIngredients {
                leftOutRows(leftOut)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .styleCCard(padding: 0)
        .sheet(isPresented: $addingIngredient) {
            AddIngredientSheet(servings: servings) { await add($0) }
        }
    }

    /// Every ingredient with Leave out, then Add an ingredient.
    private var changingRows: some View {
        VStack(spacing: 0) {
            ForEach(ingredients) { ingredient in
                HStack(spacing: 10) {
                    Text(ingredient.recipeText(weightSystem))
                        .font(.dm(.subheadline))
                        .foregroundStyle(.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if changingIngredient == ingredient.id {
                        ProgressView().frame(minWidth: 44, minHeight: 44)
                    } else {
                        Button("Leave out") { leaveOut(ingredient) }
                            .font(.dm(.caption).weight(.heavy))
                            .foregroundStyle(.dangertext)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                            .buttonStyle(.pressable)
                            .disabled(changingIngredient != nil)
                            .accessibilityLabel("Leave out \(ingredient.name)")
                    }
                }
                .frame(minHeight: 40)
                Divider().overlay(Color.linesoft)
            }
            Button { addingIngredient = true } label: {
                Label("Add an ingredient", systemImage: "plus")
                    .font(.dm(.subheadline).weight(.semibold))
                    .foregroundStyle(.accenttext)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .disabled(changingIngredient != nil)
        }
    }

    /// What's been left out of this meal, to put back.
    private func leftOutRows(_ leftOut: [Ingredient]) -> some View {
        VStack(spacing: 0) {
            Text("LEFT OUT")
                .font(.dm(.caption).weight(.bold))
                .foregroundStyle(.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 14)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(leftOut) { ingredient in
                let shown = recipe.servings == servings ? ingredient
                    : ingredient.scaled(by: Double(servings) / Double(max(recipe.servings, 1)))
                HStack(spacing: 10) {
                    Text(shown.recipeText(weightSystem))
                        .font(.dm(.subheadline))
                        .strikethrough()
                        .foregroundStyle(.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("\(ingredient.name), left out")
                    Button("Put back") { putBack(ingredient) }
                        .font(.dm(.caption).weight(.heavy))
                        .foregroundStyle(.accenttext)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                        .buttonStyle(.pressable)
                        .accessibilityLabel("Put back \(ingredient.name)")
                }
                .frame(minHeight: 40)
            }
        }
    }

    @AppStorage(WeightSystem.defaultsKey) private var weightSystem: WeightSystem = .metric

    private func leaveOut(_ shown: Ingredient) {
        guard let original = recipe.ingredients.first(where: { $0.id == shown.id }) else { return }
        changingIngredient = original.id
        Task {
            defer { changingIngredient = nil }
            do throws(PhotoEstimateError) {
                let estimate = try await estimator.estimate(original, in: recipe)
                saveChanged(RecipeChanges.leaveOut(original.id, from: recipe, estimate: estimate))
            } catch {
                Feedback.play(.error)
                message = "Nothing was changed, because the calories couldn't be worked out. \(error.message)"
            }
        }
    }

    private func putBack(_ ingredient: Ingredient) {
        saveChanged(RecipeChanges.putBack(ingredient.id, in: recipe))
    }

    /// Adds a typed ingredient; returns a message if it couldn't.
    private func add(_ typed: Ingredient) async -> String? {
        var ingredient = typed
        ingredient.quantity = typed.quantity.map { RecipeChanges.quantity($0, shownFor: servings, recipe: recipe) }
        do throws(PhotoEstimateError) {
            let estimate = try await estimator.estimate(ingredient, in: recipe)
            return saveChanged(RecipeChanges.add(ingredient, to: recipe, estimate: estimate)) ? nil
                : "Your meal wasn't changed. Please try again."
        } catch {
            return "It wasn't added, because the calories couldn't be worked out. \(error.message)"
        }
    }

    @discardableResult
    private func saveChanged(_ changed: Recipe) -> Bool {
        do {
            try withLarderAnimation { try store.updateRecipe(changed) }
        } catch {
            Feedback.play(.error)
            message = "Your meal wasn't changed. Please try again."
            return false
        }
        _ = try? store.updateShoppingFromPlan()
        Feedback.play(.tick)
        return true
    }

    private var ingredientRows: some View {
        let checks = SpiceRack.checks(ingredients, pantry: store.pantry)
        let staples = Set(checks.map(\.ingredient.id))
        let main = ingredients.filter { !staples.contains($0.id) }
        return VStack(spacing: 0) {
            ForEach(main) { ingredient in
                let status = RecipeMatching.status(of: ingredient, in: store.pantry)
                IngredientRow(ingredient: ingredient, status: status,
                              gotIt: { gotIt(ingredient) },
                              similar: status == .buy ? GotIt.similar(ingredient.name, in: store.pantry) : [],
                              useInstead: { useInstead(ingredient, item: $0) })
                if ingredient.id != main.last?.id {
                    Divider().overlay(Color.linesoft)
                }
            }
            if !checks.isEmpty {
                // Staples (LARD-140): Have it or Need it, no amounts. Ones marked Have aren't asked again.
                Text("CHECK YOU HAVE")
                    .font(.dm(.caption).weight(.bold))
                    .foregroundStyle(.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, main.isEmpty ? 10 : 14)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(checks) { check in
                    StapleCheckRow(check: check) { status in setStaple(check, status) }
                    if check.id != checks.last?.id {
                        Divider().overlay(Color.linesoft)
                    }
                }
            }
        }
    }

    private var methodList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("METHOD")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.muted)
                .padding(.top, sizeClass == .regular ? 0 : 4)
            if let url = RecipeImport.sourceURL(recipe) {
                // Imported (Tommy, 21/12): the method stays on the site it came from.
                Link(destination: url) {
                    Label("Method on \(RecipeImport.sourceName(recipe) ?? url.host() ?? "the web")", systemImage: "arrow.up.right.square")
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(minHeight: 44)
                }
                .accessibilityHint("Opens the recipe page in Safari")
            } else {
                methodSteps
            }
        }
    }

    private var methodSteps: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(recipe.method.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.muted)
                    Text(step)
                        .foregroundStyle(.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.dm(.subheadline))
                .accessibilityElement(children: .combine)
                StepTimerChips(recipe: recipe.title, step: index + 1, text: step)
                    .padding(.leading, 22)
            }
        }
    }

    /// Not planned yet (Tommy, 21/12): into this week, and what's missing onto the list.
    private var addToWeekButton: some View {
        Button { addingToWeek = true } label: {
            Label("Add to week", systemImage: "calendar.badge.plus")
                .font(.dm(.body).weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(Color.onaccent)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.hero, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityHint("Pick a day. What you don't have goes on the shopping list")
    }

    @ViewBuilder
    private var missingAndLogButtons: some View {
        if !RecipeMatching.missing(ingredients, in: store.pantry).isEmpty {
            Button(action: addMissing) {
                Text("Add missing")
                    .font(.dm(.body).weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.ink)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1))
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityHint("Adds what you don't have to the shopping list")
        }
        Button {
            cooking = CookingSheetItem(changes: PantryDeduction.changes(for: ingredients, pantry: store.pantry))
        } label: {
            Text("Log it")
                .font(.dm(.body).weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(Color.onaccent)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.accent, in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }

    private var cookedBar: some View {
        VStack(spacing: 6) {
            if let entry, let cookedAt = entry.cookedAt {
                HStack(spacing: 10) {
                    Label {
                        Text("Logged \(cookedAt.formatted(.dateTime.weekday(.wide)))")
                    } icon: {
                        // A small celebration when it's just been cooked (LARD-81).
                        Image(systemName: "checkmark.circle.fill")
                            .symbolEffect(.bounce.up.byLayer, options: .repeat(2), value: celebrate)
                    }
                        .font(.dm(.subheadline).weight(.semibold))
                        .foregroundStyle(.accenttext)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.accenttint, in: .rect(cornerRadius: StyleC.radius))
                        .overlay { CelebrationBurst(trigger: celebrate) }
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
                    // Undo from the plan row afterwards: only on the phone that marked it (LARD-70).
                    if let record = undoRecord(for: entry) {
                        Button("Undo") { undo(record) }
                            .font(.dm(.body).weight(.semibold))
                            .foregroundStyle(.ink)
                            .frame(minWidth: 88, minHeight: 50)
                            .overlay(RoundedRectangle(cornerRadius: StyleC.radius).stroke(Color.ink, lineWidth: 1))
                            .accessibilityHint("Puts the ingredients back in the larder and un-marks the meal")
                    }
                }
                ratingRow
            } else {
                // One row when it fits; "Add to week" on its own row above when it doesn't (big text).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        if entry == nil { addToWeekButton }
                        missingAndLogButtons
                    }
                    VStack(spacing: 10) {
                        if entry == nil { addToWeekButton }
                        HStack(spacing: 10) { missingAndLogButtons }
                    }
                }
                Text("\"Log it\" takes the ingredients out of your larder")
                    .font(.dm(.caption))
                    .foregroundStyle(.muted)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(Color.bg)
    }
}

extension RecipeView {
    /// "How was it?": an optional thumbs up or down (LARD-75). Tap again to clear.
    /// Liked meals come first in Plan my week; disliked ones are never suggested again.
    fileprivate var ratingRow: some View {
        let current = recipe.rating
        return AdaptiveStack(spacing: 10) {
            Text(current == nil ? "How was it?" : current == .up ? "You liked it" : "Won't suggest it again")
                .font(.dm(.subheadline))
                .foregroundStyle(.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                rateButton(.up, current: current, symbol: "hand.thumbsup", label: "Liked it")
                rateButton(.down, current: current, symbol: "hand.thumbsdown", label: "Didn't like it")
            }
        }
        .frame(minHeight: 44)
    }

    private func rateButton(_ rating: MealRating, current: MealRating?, symbol: String, label: String) -> some View {
        let selected = current == rating
        return Button {
            do {
                try withLarderAnimation { try store.setRating(selected ? nil : rating, for: recipe) }
                Feedback.play(selected ? .tap : .success)
            } catch {
                Feedback.play(.error)
                message = "Your rating wasn't saved. Please try again."
            }
        } label: {
            Image(systemName: selected ? symbol + ".fill" : symbol)
                .symbolEffect(.bounce, value: selected)
                .font(.dm(.body).weight(.semibold))
                .foregroundStyle(selected ? (rating == .up ? Color.accenttext : Color.dangertext) : Color.ink)
                .frame(width: 56, height: 44)
                .background(selected ? (rating == .up ? Color.accenttint : Color.dangertint) : Color.surface,
                            in: .rect(cornerRadius: StyleC.radius))
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "Clears your rating" : rating == .up ? "Plan my week will suggest it first" : "Stockfit won't suggest it again")
    }

    fileprivate func undoRecord(for entry: PlanEntry) -> CookedRecord? {
        _ = recordsVersion
        return CookedRecords.shared.latest(forPlanEntry: entry.id)
    }

    /// "Got it" (LARD-97): it was bought and never scanned, so it goes in the larder now.
    fileprivate func setStaple(_ check: SpiceRack.Check, _ status: StapleStatus) {
        do {
            try withLarderAnimation { try store.setStaple(check.item?.name ?? check.ingredient.name, status) }
            Feedback.play(.tick)
            if status == .out { message = "\(check.item?.name ?? check.ingredient.name) is on the shopping list." }
        } catch {
            Feedback.play(.error)
        }
    }

    fileprivate func gotIt(_ ingredient: Ingredient) {
        let item = GotIt.pantryItem(ingredient.name, recipe: Recipe(title: recipe.title, servings: servings,
                                                                     ingredients: [ingredient], method: []))
        do {
            try withLarderAnimation { try store.add(item) }
            _ = try? store.updateShoppingFromPlan()
            Feedback.play(.success)
            message = "Added \(item.name.lowercased()) to the larder."
        } catch {
            Feedback.play(.error)
            message = "That wasn't saved. Please try again."
        }
    }

    /// "Use … instead" (LARD-100): chicken breast where it says chicken thighs. A planned meal is
    /// changed in the plan; anything else just on this screen.
    fileprivate func useInstead(_ ingredient: Ingredient, item: PantryItem) {
        let changed = GotIt.substitute(ingredient.name, with: item, in: recipe)
        do {
            if entry != nil {
                try withLarderAnimation { try store.updateRecipe(changed) }
                _ = try? store.updateShoppingFromPlan()
            } else {
                withLarderAnimation { full = changed }
            }
            Feedback.play(.success)
            message = "Using \(item.name.lowercased()) instead of \(ingredient.name.lowercased())."
        } catch {
            Feedback.play(.error)
            message = "That wasn't saved. Please try again."
        }
    }

    /// "Add missing": what this recipe needs that the pantry doesn't have, onto the shopping list.
    fileprivate func addMissing() {
        let reason = entry.map { "\($0.day.formatted(.dateTime.weekday(.wide))) · \(recipe.title)" } ?? recipe.title
        let items = RecipeMatching.missing(ingredients, in: store.pantry).map { ingredient in
            ShoppingItem(name: ingredient.name,
                         quantity: ingredient.quantity.map { ShoppingPlanner.roundUp($0, unit: ingredient.unit) },
                         unit: ingredient.unit, aisle: ShoppingAisle.classify(ingredient.name), note: reason, origin: .manual)
        }
        do {
            let added = try store.addToShopping(items)
            message = added == 0 ? "They're already on the shopping list." : "Added \(added) to the shopping list."
        } catch {
            message = "Your shopping list wasn't changed. Please try again."
        }
    }
}

private struct CookingSheetItem: Identifiable {
    let id = UUID()
    let changes: [PantryChange]
}

/// A staple in "Check you have": Have it or Need it (LARD-140).
private struct StapleCheckRow: View {
    let check: SpiceRack.Check
    var set: (StapleStatus) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { name; Spacer(minLength: 6); actions }
            VStack(alignment: .leading, spacing: 4) { name; actions }
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .contain)
    }

    private var name: some View {
        Text(check.ingredient.displayText)
            .font(.dm(.subheadline))
            .foregroundStyle(.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var actions: some View {
        if check.isSettled {
            Label("Have", systemImage: "checkmark")
                .font(.dm(.caption).weight(.semibold))
                .foregroundStyle(.accenttext)
        } else {
            HStack(spacing: 6) {
                if check.item?.staple == .out {
                    Text("On the list")
                        .font(.dm(.caption).weight(.semibold))
                        .foregroundStyle(.dangertext)
                } else {
                    button("Need it", status: .out)
                }
                button("Have it", status: .have)
            }
        }
    }

    private func button(_ title: String, status: StapleStatus) -> some View {
        Button { set(status) } label: {
            Text(title)
                .font(.dm(.caption).weight(.heavy))
                .foregroundStyle(.accenttext)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentline, lineWidth: StyleC.border))
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("\(check.ingredient.name): \(title)")
    }
}

private struct IngredientRow: View {
    let ingredient: Ingredient
    let status: IngredientStatus
    /// "Got it" on a thing to buy (LARD-97).
    var gotIt: () -> Void = {}
    /// Larder items that could stand in, and using one (LARD-100).
    var similar: [PantryItem] = []
    var useInstead: (PantryItem) -> Void = { _ in }
    @AppStorage(WeightSystem.defaultsKey) private var system: WeightSystem = .metric

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(dot)
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(Color.onaccent)
            }
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
            Text(ingredient.recipeText(system))
                .font(.dm(.subheadline))
                .foregroundStyle(.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            if status == .buy {
                Menu {
                    Button("I've got this", systemImage: "checkmark.circle", action: gotIt)
                    if !similar.isEmpty {
                        Section("Use from the larder instead") {
                            ForEach(similar) { item in
                                Button("Use \(item.name.lowercased())", systemImage: "arrow.triangle.swap") { useInstead(item) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(label)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(labelColour)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel("Buy")
                .accessibilityHint("Mark it as already in if you've got it")
            } else {
                Text(label)
                    .font(.dm(.caption).weight(.semibold))
                    .foregroundStyle(labelColour)
            }
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: status == .buy ? .contain : .combine)
    }

    private var dot: Color {
        switch status {
        case .have: .accent
        case .staple: .linestrong
        case .buy: .danger
        }
    }

    private var symbol: String {
        switch status {
        case .have: "checkmark"
        case .staple: "minus"
        case .buy: "plus"
        }
    }

    private var label: String {
        switch status {
        case .have: "Have"
        case .staple: "Staple"
        case .buy: "Buy"
        }
    }

    private var labelColour: Color {
        switch status {
        case .have: .accenttext
        case .staple: .muted
        case .buy: .dangertext
        }
    }
}

#Preview("Recipe · light") {
    NavigationStack { RecipeView(route: RecipeRoute(recipe: Recipe.samples[0])) }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.light)
}

#Preview("Recipe · dark") {
    NavigationStack { RecipeView(route: RecipeRoute(recipe: Recipe.samples[0])) }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}

#Preview("Recipe · short idea, writing") {
    var idea = Recipe.samples[1]
    idea.ingredients = []
    idea.method = []
    idea.pitch = "Quick eggy supper that finishes the spinach."
    return NavigationStack { RecipeView(route: RecipeRoute(recipe: idea)) }
        .environment(HouseholdStore.preview())
        .environment(IdeasModel(service: FixtureMealIdeasService(delay: .zero),
                                details: FixtureRecipeDetailService(delay: .seconds(3600))))
        .environment(MealSwapModel(service: FixtureMealIdeasService(delay: .zero)))
        .environment(HealthModel.preview())
        .modelContainer(PrivateStore.preview())
        .preferredColorScheme(.dark)
}
