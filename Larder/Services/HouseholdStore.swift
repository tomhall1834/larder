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
        let request = NSFetchRequest<PantryItemEntity>(entityName: "PantryItem")
        do {
            pantry = try context.fetch(request).map(\.value)
        } catch {
            Self.log.error("Pantry fetch failed: \(error.localizedDescription, privacy: .public)")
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
        let request = NSFetchRequest<PantryItemEntity>(entityName: "PantryItem")
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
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
    static func preview(_ items: [PantryItem] = PantryItem.samples) -> HouseholdStore {
        let store = HouseholdStore(kind: .inMemory)
        try? store.add(items)
        return store
    }
}
