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
    }

    static let cloudKitContainerID = "iCloud.com.tommyhall.Larder"
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "HouseholdStore")

    private(set) var pantry: [PantryItem] = []
    private(set) var plan: [PlanEntry] = []
    private(set) var loadError: String?

    @ObservationIgnored private let container: NSPersistentCloudKitContainer
    @ObservationIgnored private var privateStore: NSPersistentStore?
    @ObservationIgnored private var sharedStore: NSPersistentStore?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?

    private var context: NSManagedObjectContext { container.viewContext }

    init(kind: Kind = .onDisk) {
        container = NSPersistentCloudKitContainer(name: "Household", managedObjectModel: HouseholdSchema.model)
        container.persistentStoreDescriptions = Self.storeDescriptions(kind: kind)

        var errors: [String] = []
        container.loadPersistentStores { _, error in
            if let error { errors.append(error.localizedDescription) }
        }
        if !errors.isEmpty {
            Self.log.error("Couldn't open the household store: \(errors.joined(separator: "; "), privacy: .public)")
            loadError = "Couldn't open your pantry. Try restarting Larder."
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
        reload()
    }

    // MARK: Store set-up

    private static func storeDescriptions(kind: Kind) -> [NSPersistentStoreDescription] {
        ["private", "shared"].map { scope in
            let description: NSPersistentStoreDescription
            switch kind {
            case .onDisk:
                let url = NSPersistentContainer.defaultDirectoryURL().appending(path: "Household-\(scope).sqlite")
                description = NSPersistentStoreDescription(url: url)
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
        guard kind == .onDisk else { return nil }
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

    func update(_ item: PantryItem) throws {
        guard let entity = entity(for: item.id) else { return }
        entity.apply(item)
        try save()
    }

    func delete(_ id: PantryItem.ID) throws {
        guard let entity = entity(for: id) else { return }
        context.delete(entity)
        try save()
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

    /// "Cooked it": applies the pantry changes and marks the plan entry cooked, in one save.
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
        if let recipe, (recipe.planEntries ?? []).allSatisfy({ $0 == entry || $0.isDeleted }) {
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
    static func preview(_ items: [PantryItem] = PantryItem.samples, withPlan: Bool = false) -> HouseholdStore {
        let store = HouseholdStore(kind: .inMemory)
        try? store.add(items)
        if withPlan {
            let days = WeekPlan.days()
            for (index, recipe) in Recipe.samples.enumerated() where index < days.count {
                try? store.addToPlan(recipe, on: days[index == 2 ? 3 : index])
            }
            try? store.skip(day: days[4])
        }
        return store
    }
}
