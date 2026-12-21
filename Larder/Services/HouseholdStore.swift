import CloudKit
import CoreData
import Observation
import os

/// The shared household store: pantry now, plan/recipes/shopping later.
///
/// Backed by `NSPersistentCloudKitContainer` with two stores, as in docs/decisions.md:
/// - `Household-private.sqlite`: households you own (CloudKit private database)
/// - `Household-shared.sqlite`: households you've joined (CloudKit shared database)
///
/// With `LARDER_CLOUDKIT = NO` both stores are local only (no CloudKit options).
/// History tracking and remote-change notifications are always on, so turning
/// CloudKit on later only changes `cloudKitOptions(for:)`.
///
/// Views read plain `PantryItem` values; Core Data objects stay on the main actor.
@MainActor
@Observable
final class HouseholdStore {
    enum Kind {
        case onDisk
        case inMemory
        /// Store files in this folder (migration tests).
        case directory(URL)
    }

    static let cloudKitContainerID = "iCloud.com.tommyhall.Larder"
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "HouseholdStore")

    private(set) var pantry: [PantryItem] = []
    private(set) var plan: [PlanEntry] = []
    private(set) var shopping: [ShoppingItem] = []
    /// Prep and bake (schema 6), by day.
    private(set) var batches: [Batch] = []
    /// The recipe book's additions from Claude and the titles taken out (LARD-94). Shared.
    private(set) var bookAdded: [Recipe] = []
    private(set) var bookRemoved: Set<String> = []
    /// From the last "Update from plan": things left off because the pantry has them.
    private(set) var shoppingCovered: [String] = []
    private(set) var loadError: String?

    @ObservationIgnored private let container: NSPersistentCloudKitContainer
    @ObservationIgnored private var privateStore: NSPersistentStore?
    @ObservationIgnored private var sharedStore: NSPersistentStore?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?

    private var context: NSManagedObjectContext { container.viewContext }

    init(kind: Kind = .onDisk) {
        container = NSPersistentCloudKitContainer(name: "Household", managedObjectModel: HouseholdSchema.model)
        container.persistentStoreDescriptions = Self.storeDescriptions(kind: kind)
        // Old store files are brought up to the current model first (LARD-75).
        for url in container.persistentStoreDescriptions.compactMap(\.url) where !(url.path().hasPrefix("/dev/null")) {
            do {
                try HouseholdSchema.migrateIfNeeded(storeAt: url)
            } catch {
                Self.log.error("Household store migration failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        var errors: [String] = []
        container.loadPersistentStores { _, error in
            if let error { errors.append(error.localizedDescription) }
        }
        if !errors.isEmpty {
            Self.log.error("Couldn't open the household store: \(errors.joined(separator: "; "), privacy: .public)")
            loadError = "Couldn't open your larder. Try restarting Stockfit."
        }

        let coordinator = container.persistentStoreCoordinator
        privateStore = coordinator.persistentStores.first { $0.url?.lastPathComponent.hasPrefix("Household-private") == true }
            ?? coordinator.persistentStores.first
        sharedStore = coordinator.persistentStores.first { $0.url?.lastPathComponent.hasPrefix("Household-shared") == true }

        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergePolicy.mergeByPropertyObjectTrump
        context.name = "viewContext"

        changeObserver = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: context, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        backfillMealTypes()
        reload()
    }

    /// Recipes saved before LARD-79 get meal types from their title, once (no Claude call).
    /// Returns how many were filled.
    @discardableResult
    func backfillMealTypes() -> Int {
        let request = NSFetchRequest<RecipeEntity>(entityName: "Recipe")
        request.predicate = NSPredicate(format: "mealTypes == nil")
        guard let recipes = try? context.fetch(request), !recipes.isEmpty else { return 0 }
        for recipe in recipes {
            recipe.mealTypes = MealTypeRules.guess(title: recipe.title ?? "").map(\.rawValue).joined(separator: ",")
        }
        do {
            try save()
        } catch {
            Self.log.error("Meal type back-fill failed: \(error.localizedDescription, privacy: .public)")
        }
        return recipes.count
    }

    // MARK: Store set-up

    private static func storeDescriptions(kind: Kind) -> [NSPersistentStoreDescription] {
        ["private", "shared"].map { scope in
            let description: NSPersistentStoreDescription
            switch kind {
            case .onDisk:
                let url = NSPersistentContainer.defaultDirectoryURL().appending(path: "Household-\(scope).sqlite")
                description = NSPersistentStoreDescription(url: url)
            case .directory(let folder):
                description = NSPersistentStoreDescription(url: folder.appending(path: "Household-\(scope).sqlite"))
            case .inMemory:
                // Distinct in-memory stores; the URL only names them.
                description = NSPersistentStoreDescription(url: URL(filePath: "/dev/null").appending(path: "Household-\(scope)"))
                description.type = NSInMemoryStoreType
            }
            description.shouldAddStoreAsynchronously = false
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
            description.cloudKitContainerOptions = cloudKitOptions(scope: scope, kind: kind)
            return description
        }
    }

    private static func cloudKitOptions(scope: String, kind: Kind) -> NSPersistentCloudKitContainerOptions? {
        #if CLOUDKIT
        guard case .onDisk = kind else { return nil }
        let options = NSPersistentCloudKitContainerOptions(containerIdentifier: cloudKitContainerID)
        options.databaseScope = scope == "shared" ? .shared : .private
        return options
        #else
        return nil
        #endif
    }

    // MARK: Household

    /// The household new items go into: one you've joined if any, otherwise your own
    /// (created on first use, in the private store so it can be shared later).
    private func currentHousehold() -> HouseholdEntity {
        let request = NSFetchRequest<HouseholdEntity>(entityName: "Household")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let households = (try? context.fetch(request)) ?? []
        if let joined = households.first(where: { $0.objectID.persistentStore == sharedStore && sharedStore != nil }) {
            return joined
        }
        if let own = households.first { return own }

        let household = HouseholdEntity(entity: HouseholdSchema.model.entitiesByName["Household"]!, insertInto: context)
        household.id = UUID()
        household.createdAt = .now
        if let privateStore { context.assign(household, to: privateStore) }
        return household
    }

    /// For tests: how many household roots exist (should stay at one).
    var householdCount: Int {
        (try? context.count(for: NSFetchRequest<HouseholdEntity>(entityName: "Household"))) ?? 0
    }

    // MARK: Pantry

    func reload() {
        do {
            pantry = try context.fetch(NSFetchRequest<PantryItemEntity>(entityName: "PantryItem")).map(\.value)
            let planRequest = NSFetchRequest<PlanEntryEntity>(entityName: "PlanEntry")
            planRequest.sortDescriptors = [NSSortDescriptor(key: "day", ascending: true)]
            plan = try context.fetch(planRequest).map(\.value)
            let shoppingRequest = NSFetchRequest<ShoppingItemEntity>(entityName: "ShoppingItem")
            shoppingRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
            shopping = try context.fetch(shoppingRequest).map(\.value)
            let batchRequest = NSFetchRequest<BatchEntity>(entityName: "Batch")
            batchRequest.sortDescriptors = [NSSortDescriptor(key: "day", ascending: true)]
            batches = try context.fetch(batchRequest).map(\.value)
            let households = try context.fetch(NSFetchRequest<HouseholdEntity>(entityName: "Household"))
            // Joined household first, like `currentHousehold()`, without creating one.
            let household = households.first { $0.objectID.persistentStore == sharedStore && sharedStore != nil } ?? households.first
            bookAdded = RecipeBook.decode(household?.bookAddedJSON)
            bookRemoved = RecipeBook.keys(household?.bookRemoved)
        } catch {
            Self.log.error("Household fetch failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func add(_ items: [PantryItem]) throws {
        guard !items.isEmpty else { return }
        let household = currentHousehold()
        let store = household.objectID.persistentStore ?? privateStore
        for item in items {
            let entity = PantryItemEntity(entity: HouseholdSchema.model.entitiesByName["PantryItem"]!, insertInto: context)
            entity.apply(item)
            entity.household = household
            if let store { context.assign(entity, to: store) }
        }
        try save()
    }

    func add(_ item: PantryItem) throws { try add([item]) }

    // Changing or removing larder items checks the week's plan again (Tommy, 21/12): anything a planned
    // meal still needs goes back on the shopping list, and Undo takes it off again. The result says what
    // changed on the list, so the larder can say so.

    @discardableResult
    func update(_ item: PantryItem) throws -> ShoppingChanges {
        guard let entity = entity(for: item.id) else { return ShoppingChanges() }
        entity.apply(item)
        try save()
        return shoppingAfterLarderChange()
    }

    @discardableResult
    func delete(_ id: PantryItem.ID) throws -> ShoppingChanges {
        try delete([id])
    }

    /// Removes several items in one save (multi-select, LARD-71).
    @discardableResult
    func delete(_ ids: [PantryItem.ID]) throws -> ShoppingChanges {
        let entities = ids.compactMap { entity(for: $0) }
        guard !entities.isEmpty else { return ShoppingChanges() }
        entities.forEach(context.delete)
        try save()
        return shoppingAfterLarderChange()
    }

    /// Undo: puts items back exactly as they were, updating ones that still exist
    /// and re-adding ones that were removed (same ids).
    @discardableResult
    func restore(_ items: [PantryItem]) throws -> ShoppingChanges {
        var missing: [PantryItem] = []
        for item in items {
            if let entity = entity(for: item.id) { entity.apply(item) } else { missing.append(item) }
        }
        if missing.isEmpty { try save() } else { try add(missing) }
        return shoppingAfterLarderChange()
    }

    /// The larder changed itself; a failure here leaves the list as it was, and the next change retries.
    private func shoppingAfterLarderChange() -> ShoppingChanges {
        (try? updateShoppingFromPlan()) ?? ShoppingChanges()
    }

    private func entity(for id: UUID) -> PantryItemEntity? {
        fetchOne("PantryItem", id: id)
    }

    private func fetchOne<T: NSManagedObject>(_ entityName: String, id: UUID) -> T? {
        let request = NSFetchRequest<T>(entityName: entityName)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    /// Inserts a new object into the current household's store.
    private func insert<T: NSManagedObject>(_ entityName: String, in household: HouseholdEntity) -> T {
        let object = T(entity: HouseholdSchema.model.entitiesByName[entityName]!, insertInto: context)
        if let store = household.objectID.persistentStore ?? privateStore { context.assign(object, to: store) }
        return object
    }

    // MARK: Plan

    /// Plans a recipe for a day, replacing whatever was planned for that day and slot.
    func addToPlan(_ recipe: Recipe, on day: Date, slot: MealSlot = .dinner, calendar: Calendar = .current) throws {
        let household = currentHousehold()
        clear(day: day, slot: slot, calendar: calendar)
        let recipeEntity: RecipeEntity = fetchOne("Recipe", id: recipe.id) ?? {
            let new: RecipeEntity = insert("Recipe", in: household)
            new.household = household
            return new
        }()
        recipeEntity.apply(recipe)
        let entry: PlanEntryEntity = insert("PlanEntry", in: household)
        entry.id = UUID()
        entry.day = calendar.startOfDay(for: day)
        entry.slot = slot.rawValue
        entry.recipe = recipeEntity
        entry.household = household
        try save()
    }

    /// Fills in a planned recipe in place (LARD-88): the full recipe for a short idea that was swapped
    /// in straight away. The plan entry keeps its id. Does nothing if the recipe is no longer saved.
    func updateRecipe(_ recipe: Recipe) throws {
        // A recipe book idea gets its full recipe once, for next time too (LARD-94).
        if let index = bookAdded.firstIndex(where: { $0.id == recipe.id }), bookAdded[index].isOutline, !recipe.isOutline {
            var added = bookAdded
            added[index] = recipe
            added[index].rating = nil
            try setBook(added: added, removed: bookRemoved)
        }
        guard let entity: RecipeEntity = fetchOne("Recipe", id: recipe.id) else { return }
        entity.apply(recipe)
        try save()
    }

    // MARK: Recipe book (LARD-94)

    /// The book as it stands: bundled and added, without removed or thumbs-down meals.
    var recipeBook: [Recipe] { RecipeBook.recipes(added: bookAdded, removed: bookRemoved, plan: plan) }

    /// Adds recipes to the shared book (new titles only), keeping at most `RecipeBook.maxAdded`.
    @discardableResult
    func addToBook(_ recipes: [Recipe]) throws -> Int {
        var added = bookAdded
        var known = Set((RecipeBook.bundled + added).map { RecipeMatching.normalised($0.title) })
        var count = 0
        for recipe in recipes where known.insert(RecipeMatching.normalised(recipe.title)).inserted {
            var copy = recipe
            copy.rating = nil
            added.append(copy)
            count += 1
        }
        try setBook(added: RecipeBook.trimmed(added), removed: bookRemoved.subtracting(recipes.map { RecipeMatching.normalised($0.title) }))
        return count
    }

    /// The bookmark on a recipe (Tommy, 14/12): saved to the shared book, or unsaved.
    func toggleSaved(_ recipe: Recipe) throws {
        try setBook(added: RecipeBook.trimmed(RecipeBook.toggleSaved(recipe, added: bookAdded)),
                    removed: bookRemoved.subtracting([RecipeMatching.normalised(recipe.title)]))
    }

    func isSaved(_ title: String) -> Bool { RecipeBook.isSaved(title, added: bookAdded) }

    /// "Not for us": out of the book for both of you. `restore` puts it back.
    func removeFromBook(_ title: String) throws {
        try setBook(added: bookAdded, removed: bookRemoved.union([RecipeMatching.normalised(title)]))
    }

    func restoreToBook(_ title: String) throws {
        try setBook(added: bookAdded, removed: bookRemoved.subtracting([RecipeMatching.normalised(title)]))
    }

    private func setBook(added: [Recipe], removed: Set<String>) throws {
        let household = currentHousehold()
        household.bookAddedJSON = RecipeBook.encode(added)
        household.bookRemoved = removed.sorted().joined(separator: "\n")
        bookAdded = added
        bookRemoved = removed
        try save()
    }

    /// Thumbs up, down, or nil to clear (LARD-75). Set on every saved copy of the meal
    /// (same title), so it reads the same whichever day it was planned on.
    func setRating(_ rating: MealRating?, for recipe: Recipe) throws {
        let key = RecipeMatching.normalised(recipe.title)
        let request = NSFetchRequest<RecipeEntity>(entityName: "Recipe")
        let matches = (try context.fetch(request)).filter {
            $0.id == recipe.id || RecipeMatching.normalised($0.title ?? "") == key
        }
        for entity in matches { entity.rating = rating?.rawValue }
        try save()
    }

    /// Marks a day as skipped (eating out, takeaway).
    func skip(day: Date, slot: MealSlot = .dinner, note: String = "Out / takeaway", calendar: Calendar = .current) throws {
        let household = currentHousehold()
        clear(day: day, slot: slot, calendar: calendar)
        let entry: PlanEntryEntity = insert("PlanEntry", in: household)
        entry.id = UUID()
        entry.day = calendar.startOfDay(for: day)
        entry.slot = slot.rawValue
        entry.note = note
        entry.household = household
        try save()
    }

    /// "Clear the week" (LARD-99): several meals out of the plan in one save.
    func removePlanEntries(_ ids: [PlanEntry.ID]) throws {
        for id in ids {
            if let entry: PlanEntryEntity = fetchOne("PlanEntry", id: id) { deleteKeepingRecipeTidy(entry) }
        }
        try save()
    }

    /// Puts cleared meals back, for Undo.
    func restorePlanEntries(_ entries: [PlanEntry]) throws {
        for entry in entries {
            if let recipe = entry.recipe {
                try addToPlan(recipe, on: entry.day, slot: entry.slot)
            } else {
                try skip(day: entry.day, slot: entry.slot, note: entry.note ?? "Out / takeaway")
            }
        }
    }

    func removePlanEntry(_ id: PlanEntry.ID) throws {
        guard let entry: PlanEntryEntity = fetchOne("PlanEntry", id: id) else { return }
        deleteKeepingRecipeTidy(entry)
        try save()
    }

    /// Applies a drag in the week list: each moved entry takes its new day.
    func moveEntries(_ moves: [(id: PlanEntry.ID, day: Date)]) throws {
        for move in moves {
            let entry: PlanEntryEntity? = fetchOne("PlanEntry", id: move.id)
            entry?.day = move.day
        }
        try save()
    }

    /// Moves meals to a new day and slot (LARD-80), then updates the shopping list from the plan,
    /// so what each day claims from the pantry follows the meals.
    func moveEntries(_ moves: [PlanMove], now: Date = .now) throws {
        guard !moves.isEmpty else { return }
        for move in moves {
            let entry: PlanEntryEntity? = fetchOne("PlanEntry", id: move.id)
            entry?.day = move.day
            entry?.slot = move.slot.rawValue
        }
        try save()
        _ = try updateShoppingFromPlan(now: now)
    }

    /// "Not cooked? Skip it": the meal stays in the history as not cooked, and leaves the banner.
    func skipMissed(_ entry: PlanEntry) throws {
        try skip(day: entry.day, slot: entry.slot, note: "Not cooked")
    }

    /// "Cooked it": applies the pantry changes and marks the plan entry cooked, in one save.
    /// `now` is when it was cooked, which can be an earlier day (LARD-70).
    func cooked(changes: [PantryChange], planEntry: PlanEntry.ID?, now: Date = .now) throws {
        for change in changes {
            guard let entity = entity(for: change.item.id) else { continue }
            switch change.action {
            case .useUp: context.delete(entity)
            case .reduce(let left): entity.quantity = left
            case .keep: break
            }
        }
        if let planEntry, let entry: PlanEntryEntity = fetchOne("PlanEntry", id: planEntry) {
            entry.cookedAt = now
        }
        try save()
    }

    /// Undoes a "Cooked it": the pantry items go back as they were and the meal is no longer cooked.
    func uncook(planEntry: PlanEntry.ID?, restoring before: [PantryItem]) throws {
        if let planEntry, let entry: PlanEntryEntity = fetchOne("PlanEntry", id: planEntry) {
            entry.cookedAt = nil
        }
        try restore(before)
    }

    // MARK: Prep and bake

    /// Plans a batch: the recipe, the day it's made, and where it'll go.
    func addBatch(_ recipe: Recipe, on day: Date, location: StorageLocation, calendar: Calendar = .current) throws {
        let household = currentHousehold()
        let recipeEntity: RecipeEntity = fetchOne("Recipe", id: recipe.id) ?? {
            let new: RecipeEntity = insert("Recipe", in: household)
            new.household = household
            return new
        }()
        recipeEntity.apply(recipe)
        let batch: BatchEntity = insert("Batch", in: household)
        batch.id = UUID()
        batch.day = calendar.startOfDay(for: day)
        batch.location = location.rawValue
        batch.createdAt = .now
        batch.recipe = recipeEntity
        batch.household = household
        try save()
    }

    func updateBatch(_ id: Batch.ID, day: Date, location: StorageLocation, calendar: Calendar = .current) throws {
        guard let batch: BatchEntity = fetchOne("Batch", id: id) else { return }
        batch.day = calendar.startOfDay(for: day)
        batch.location = location.rawValue
        try save()
    }

    func removeBatch(_ id: Batch.ID) throws {
        guard let batch: BatchEntity = fetchOne("Batch", id: id) else { return }
        let recipe = batch.recipe
        context.delete(batch)
        // The recipe goes too unless a plan entry or another batch still uses it.
        if let recipe, (recipe.planEntries ?? []).isEmpty, (recipe.batches ?? []).allSatisfy({ $0 == batch }) {
            context.delete(recipe)
        }
        try save()
    }

    /// "Made it": uses up the ingredients, puts the batch in the larder, and marks it made, in one save.
    /// Returns the new larder item, for Undo.
    @discardableResult
    func madeBatch(_ id: Batch.ID, changes: [PantryChange], item: PantryItem, now: Date = .now) throws -> PantryItem {
        for change in changes {
            guard let entity = entity(for: change.item.id) else { continue }
            switch change.action {
            case .useUp: context.delete(entity)
            case .reduce(let left): entity.quantity = left
            case .keep: break
            }
        }
        let household = currentHousehold()
        let entity: PantryItemEntity = insert("PantryItem", in: household)
        entity.apply(item)
        entity.household = household
        if let batch: BatchEntity = fetchOne("Batch", id: id) {
            batch.madeAt = now
            batch.location = item.location.rawValue
        }
        try save()
        return item
    }

    /// Undoes "Made it": the ingredients go back, the batch leaves the larder and isn't made.
    func unmakeBatch(_ id: Batch.ID, item: PantryItem.ID, restoring before: [PantryItem]) throws {
        if let batch: BatchEntity = fetchOne("Batch", id: id) { batch.madeAt = nil }
        if let entity = entity(for: item) { context.delete(entity) }
        try restore(before)
    }

    /// Two planned batches and a made one in the freezer, for previews and the simulator.
    func addSampleBatches() {
        for batch in Batch.samples {
            if let recipe = batch.recipe { try? addBatch(recipe, on: batch.day, location: batch.location) }
        }
        let chilli = Recipe(title: "Beef chilli", minutes: 90, kcalPerServing: 480, servings: 8, ingredients: [], method: [])
        let lastWeek = Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now
        try? addBatch(chilli, on: lastWeek, location: .freezer)
        if let made = batches.first(where: { $0.title == "Beef chilli" }) {
            let item = Batches.pantryItem(for: made, portions: 4, location: .freezer,
                                          useBy: Batches.suggestedUseBy(.freezer, madeOn: lastWeek), now: lastWeek)
            _ = try? madeBatch(made.id, changes: [], item: item, now: lastWeek)
        }
    }

    // MARK: Shopping

    /// Brings plan items on the list in step with this week's plan and the pantry.
    @discardableResult
    func updateShoppingFromPlan(now: Date = .now, calendar: Calendar = .current) throws -> ShoppingChanges {
        // Batches still to make need their ingredients bought too (prep and bake).
        let result = ShoppingPlanner.plan(plan + Batches.shoppingEntries(batches), pantry: pantry,
                                          days: WeekPlan.days(from: now, calendar: calendar),
                                          calendar: calendar)
        shoppingCovered = result.covered
        let changes = ShoppingDiff.changes(needs: result.needs, existing: shopping, now: now)
        guard !changes.isEmpty else { return changes }
        let household = currentHousehold()
        for item in changes.inserts {
            let entity: ShoppingItemEntity = insert("ShoppingItem", in: household)
            entity.apply(item)
            entity.household = household
        }
        for item in changes.updates {
            let entity: ShoppingItemEntity? = fetchOne("ShoppingItem", id: item.id)
            entity?.apply(item)
        }
        for id in changes.deletes {
            if let entity: ShoppingItemEntity = fetchOne("ShoppingItem", id: id) { context.delete(entity) }
        }
        try save()
        return changes
    }

    /// Typed-in items, or a recipe's "Add missing". Skips anything already on the list and not yet bought.
    @discardableResult
    func addToShopping(_ items: [ShoppingItem]) throws -> Int {
        let onList = Set(shopping.filter(\.isActive).map(\.key))
        var added = 0
        let household = currentHousehold()
        for item in items where !onList.contains(item.key) && !item.key.isEmpty {
            let entity: ShoppingItemEntity = insert("ShoppingItem", in: household)
            entity.apply(item)
            entity.household = household
            added += 1
        }
        // A swiped-away plan item that's now asked for again comes back.
        for entity in shoppingEntities() where entity.isDismissed && items.contains(where: { $0.key == entity.value.key }) {
            entity.isDismissed = false
            added += 1
        }
        try save()
        return added
    }

    /// Ticked: into the basket as bought, not yet in the larder, so it can be scanned in (Tommy, 12/12).
    /// Unticked: off the basket, and back out of the larder if it was added.
    func setBought(_ id: ShoppingItem.ID, _ bought: Bool, now: Date = .now) throws {
        guard let entity: ShoppingItemEntity = fetchOne("ShoppingItem", id: id) else { return }
        let item = entity.value
        if bought {
            guard !item.isBought else { return }
            entity.boughtAt = now
        } else {
            guard item.isBought else { return }
            if let pantryID = item.pantryItemID, let pantryEntity = self.entity(for: pantryID) {
                if pantryEntity.staple != nil { pantryEntity.staple = StapleStatus.out.rawValue }
                else { context.delete(pantryEntity) }
            }
            entity.boughtAt = nil
            entity.pantryItemID = nil
        }
        try save()
    }

    /// "Add to larder": bought (if it wasn't already) and into the larder, as it says on the list.
    func addBoughtToLarder(_ ids: [ShoppingItem.ID], now: Date = .now) throws {
        for id in ids {
            guard let entity: ShoppingItemEntity = fetchOne("ShoppingItem", id: id) else { continue }
            let item = entity.value
            guard item.pantryItemID == nil else { continue }
            // A staple bought goes back to Have in the spice rack, not in as a new item (LARD-140).
            if let staple = stapleEntity(named: item.name) {
                staple.staple = StapleStatus.have.rawValue
                entity.boughtAt = entity.boughtAt ?? now
                entity.pantryItemID = staple.id
                continue
            }
            let pantryItem = item.pantryItem(now: now)
            let household = currentHousehold()
            let pantryEntity: PantryItemEntity = insert("PantryItem", in: household)
            pantryEntity.apply(pantryItem)
            pantryEntity.household = household
            entity.boughtAt = entity.boughtAt ?? now
            entity.pantryItemID = pantryItem.id
        }
        try save()
    }

    // MARK: Spice rack (LARD-140)

    /// Staples in the spice rack, by name.
    var staples: [PantryItem] {
        pantry.filter(\.isStaple).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The rack's item with this name, if there is one.
    func staple(named name: String) -> PantryItem? {
        let key = RecipeMatching.normalised(name)
        return staples.first { RecipeMatching.normalised($0.name) == key }
    }

    private func stapleEntity(named name: String) -> PantryItemEntity? {
        staple(named: name).flatMap { entity(for: $0.id) }
    }

    /// Sets a staple's status, adding it to the rack if it isn't there. Out puts it on the shopping list.
    func setStaple(_ name: String, _ status: StapleStatus, now: Date = .now) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let entity = stapleEntity(named: trimmed) {
            guard entity.staple != status.rawValue else { return }
            entity.staple = status.rawValue
        } else {
            let household = currentHousehold()
            let entity: PantryItemEntity = insert("PantryItem", in: household)
            entity.apply(PantryItem(name: trimmed, location: .cupboard, source: .manual, addedAt: now, staple: status))
            entity.household = household
        }
        try save()
        reload()
        _ = try updateShoppingFromPlan(now: now)
    }

    /// "Which of these do you keep?" and a spice rack scan: each one goes in the rack as Have.
    /// One already in the cupboard as food (say, from an earlier cupboard scan) moves into the rack
    /// rather than being there twice (Tommy, 12/12).
    func addStaples(_ names: [String], now: Date = .now) throws {
        let household = currentHousehold()
        var seen = Set(staples.map { RecipeMatching.normalised($0.name) })
        for name in names where seen.insert(RecipeMatching.normalised(name)).inserted {
            let key = RecipeMatching.normalised(name)
            if let food = pantry.first(where: { !$0.isStaple && $0.location == .cupboard && RecipeMatching.normalised($0.name) == key }),
               let entity = entity(for: food.id) {
                entity.staple = StapleStatus.have.rawValue
                continue
            }
            let entity: PantryItemEntity = insert("PantryItem", in: household)
            entity.apply(PantryItem(name: name, location: .cupboard, source: .manual, addedAt: now, staple: .have))
            entity.household = household
        }
        try save()
    }

    /// Swipe to remove. Plan items are hidden (so "Update from plan" doesn't add them back); typed ones are deleted.
    func removeFromShopping(_ id: ShoppingItem.ID) throws {
        guard let entity: ShoppingItemEntity = fetchOne("ShoppingItem", id: id) else { return }
        if entity.value.origin == .plan, !entity.value.isBought {
            entity.isDismissed = true
        } else {
            context.delete(entity)
        }
        try save()
    }

    /// "Clear" on the basket: bought items leave the list (they're already in the pantry).
    func clearBought() throws {
        for entity in shoppingEntities() where entity.boughtAt != nil {
            // Bought but not added (to be scanned in): a plan item is hidden, not deleted, so
            // "Update from plan" doesn't put it back on the list while the larder still lacks it.
            if entity.pantryItemID == nil, entity.value.origin == .plan {
                entity.boughtAt = nil
                entity.isDismissed = true
            } else {
                context.delete(entity)
            }
        }
        try save()
    }

    func setReminderIDs(_ ids: [ShoppingItem.ID: String]) throws {
        for (id, reminderID) in ids {
            let entity: ShoppingItemEntity? = fetchOne("ShoppingItem", id: id)
            entity?.reminderID = reminderID
        }
        try save()
    }

    private func shoppingEntities() -> [ShoppingItemEntity] {
        (try? context.fetch(NSFetchRequest<ShoppingItemEntity>(entityName: "ShoppingItem"))) ?? []
    }

    private func clear(day: Date, slot: MealSlot, calendar: Calendar) {
        let request = NSFetchRequest<PlanEntryEntity>(entityName: "PlanEntry")
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        request.predicate = NSPredicate(format: "day >= %@ AND day < %@ AND slot == %@",
                                        start as NSDate, end as NSDate, slot.rawValue)
        for entry in (try? context.fetch(request)) ?? [] { deleteKeepingRecipeTidy(entry) }
    }

    /// Deletes a plan entry, and its recipe too if nothing else plans it.
    private func deleteKeepingRecipeTidy(_ entry: PlanEntryEntity) {
        let recipe = entry.recipe
        context.delete(entry)
        if let recipe, (recipe.planEntries ?? []).allSatisfy({ $0 == entry || $0.isDeleted }),
           (recipe.batches ?? []).allSatisfy(\.isDeleted) {
            context.delete(recipe)
        }
    }

    private func save() throws {
        guard context.hasChanges else { return }
        do {
            try context.save()
        } catch {
            context.rollback()
            Self.log.error("Save failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }
}

extension HouseholdStore {
    /// In-memory store with sample items, for previews.
    static func preview(_ items: [PantryItem] = PantryItem.samples, withPlan: Bool = false,
                        withBatches: Bool = false) -> HouseholdStore {
        let store = HouseholdStore(kind: .inMemory)
        try? store.add(items)
        if withBatches { store.addSampleBatches() }
        if withPlan {
            let days = WeekPlan.days()
            for (index, recipe) in Recipe.samples.enumerated() where index < days.count {
                try? store.addToPlan(recipe, on: days[index == 2 ? 3 : index])
            }
            try? store.skip(day: days[4])
            try? store.updateShoppingFromPlan()
            try? store.addToShopping([ShoppingItem(name: "Chicken stock cubes", aisle: .cupboard, note: "Running low")])
        }
        return store
    }
}
