import CoreData

/// The shared household Core Data model, built in code so it's easy to review.
///
/// CloudKit rules (docs/decisions.md): every attribute optional or defaulted,
/// no unique constraints, every relationship optional with an inverse.
/// Everything household-owned hangs off `Household`, so sharing that one
/// object puts the whole pantry in the same CloudKit share zone.
enum HouseholdSchema {
    /// The model version. Bump it, and add to `makeModel(version:)`, for every change, so
    /// stores on phones are migrated rather than failing to open (LARD-75).
    /// - 1: Household, PantryItem, Recipe, PlanEntry, ShoppingItem (Milestones 1a to 1c).
    /// - 2: `Recipe.rating`, the thumbs up or down after "Cooked it".
    /// - 3: `Recipe.mealTypes` (LARD-79), e.g. "breakfast,lunch". Plan slots gained "breakfast",
    ///   which needs no model change because the slot is stored as text.
    /// - 4: `Recipe.proteinG`, `carbsG`, `fatG` (LARD-87), grams a serving; 0 means not known.
    /// - 5: `Household.bookAddedJSON` and `bookRemoved` (LARD-94): the shared recipe book's additions
    ///   from Claude and the titles taken out. The bundled recipes themselves aren't stored.
    /// - 6: `Batch` (prep and bake, Tommy 07/12): a recipe made in bulk on a day, going to the fridge,
    ///   freezer or cupboard once made. Linked to Household and Recipe, like PlanEntry.
    /// - 7: `PantryItem.staple` (LARD-140): "have", "low" or "out" for salt, oils, herbs and spices,
    ///   tracked by status rather than quantity. Nil for everything else.
    static let currentVersion = 7

    nonisolated(unsafe) static let model: NSManagedObjectModel = makeModel(version: currentVersion)

    /// The model as it was at `version`. Old versions are kept so old stores can be migrated:
    /// the model is built in code, so Core Data can't find old versions in the app bundle by itself.
    static func makeModel(version: Int) -> NSManagedObjectModel {
        let household = NSEntityDescription()
        household.name = "Household"
        household.managedObjectClassName = NSStringFromClass(HouseholdEntity.self)

        let item = NSEntityDescription()
        item.name = "PantryItem"
        item.managedObjectClassName = NSStringFromClass(PantryItemEntity.self)

        household.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType, default: "Our kitchen"),
            attribute("createdAt", .dateAttributeType),
        ]
        if version >= 5 {
            // JSON array of Recipe; and normalised titles, one per line. One record keeps sync simple.
            household.properties += [attribute("bookAddedJSON", .stringAttributeType),
                                     attribute("bookRemoved", .stringAttributeType)]
        }

        item.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType, default: ""),
            attribute("location", .stringAttributeType, default: StorageLocation.fridge.rawValue),
            attribute("quantity", .doubleAttributeType, default: 1.0),
            attribute("unit", .stringAttributeType, default: PantryUnit.count.rawValue),
            attribute("useBy", .dateAttributeType),
            attribute("source", .stringAttributeType, default: PantrySource.manual.rawValue),
            attribute("addedAt", .dateAttributeType),
            attribute("barcode", .stringAttributeType),
        ]
        if version >= 7 {
            item.properties.append(attribute("staple", .stringAttributeType))
        }

        let recipe = NSEntityDescription()
        recipe.name = "Recipe"
        recipe.managedObjectClassName = NSStringFromClass(RecipeEntity.self)
        recipe.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("title", .stringAttributeType, default: ""),
            attribute("minutes", .integer64AttributeType, default: 0),
            attribute("kcalPerServing", .integer64AttributeType, default: 0),
            attribute("servings", .integer64AttributeType, default: 2),
            // Ingredients and method as JSON text: one record per recipe keeps CloudKit sync simple.
            attribute("ingredientsJSON", .stringAttributeType),
            attribute("methodJSON", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
        ]
        if version >= 2 {
            // "up", "down" or nil (not rated). Shared, like the recipe: both of you see it.
            recipe.properties.append(attribute("rating", .stringAttributeType))
        }
        if version >= 3 {
            // Comma-separated `MealType` raw values. Nil until back-filled from the title.
            recipe.properties.append(attribute("mealTypes", .stringAttributeType))
        }
        if version >= 4 {
            // Grams a serving, Claude's estimate. Defaulted like kcalPerServing: 0 = not known.
            recipe.properties += ["proteinG", "carbsG", "fatG"].map { attribute($0, .doubleAttributeType, default: 0.0) }
        }

        let entry = NSEntityDescription()
        entry.name = "PlanEntry"
        entry.managedObjectClassName = NSStringFromClass(PlanEntryEntity.self)
        entry.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("day", .dateAttributeType),
            attribute("slot", .stringAttributeType, default: MealSlot.dinner.rawValue),
            attribute("note", .stringAttributeType),
            attribute("cookedAt", .dateAttributeType),
        ]

        let shopping = NSEntityDescription()
        shopping.name = "ShoppingItem"
        shopping.managedObjectClassName = NSStringFromClass(ShoppingItemEntity.self)
        shopping.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType, default: ""),
            attribute("quantity", .doubleAttributeType, default: 0.0), // 0 = no amount
            attribute("unit", .stringAttributeType, default: "count"),
            attribute("aisle", .stringAttributeType, default: ShoppingAisle.other.rawValue),
            attribute("note", .stringAttributeType),
            attribute("origin", .stringAttributeType, default: ShoppingOrigin.manual.rawValue),
            attribute("isDismissed", .booleanAttributeType, default: false),
            attribute("boughtAt", .dateAttributeType),
            attribute("pantryItemID", .UUIDAttributeType),
            attribute("reminderID", .stringAttributeType),
            attribute("createdAt", .dateAttributeType),
        ]

        // Everything household-owned hangs off Household (same share zone).
        link(household, "pantryItems", toMany: item, "household", deleteRule: .cascadeDeleteRule)
        link(household, "recipes", toMany: recipe, "household", deleteRule: .cascadeDeleteRule)
        link(household, "planEntries", toMany: entry, "household", deleteRule: .cascadeDeleteRule)
        link(household, "shoppingItems", toMany: shopping, "household", deleteRule: .cascadeDeleteRule)
        // A recipe can be planned more than once; deleting a plan entry keeps the recipe.
        link(recipe, "planEntries", toMany: entry, "recipe", deleteRule: .nullifyDeleteRule)

        var entities = [household, item, recipe, entry, shopping]
        if version >= 6 {
            let batch = NSEntityDescription()
            batch.name = "Batch"
            batch.managedObjectClassName = NSStringFromClass(BatchEntity.self)
            batch.properties = [
                attribute("id", .UUIDAttributeType),
                attribute("day", .dateAttributeType),
                attribute("location", .stringAttributeType, default: StorageLocation.freezer.rawValue),
                attribute("madeAt", .dateAttributeType),
                attribute("createdAt", .dateAttributeType),
            ]
            link(household, "batches", toMany: batch, "household", deleteRule: .cascadeDeleteRule)
            link(recipe, "batches", toMany: batch, "recipe", deleteRule: .nullifyDeleteRule)
            entities.append(batch)
        }
        let model = NSManagedObjectModel()
        model.entities = entities
        model.versionIdentifiers = ["\(version)"]
        return model
    }

    /// Brings a store file up to the current model, one version at a time, with inferred
    /// (lightweight) mappings. Does nothing if the file is missing or already current.
    /// New attributes start empty: recipes cooked before LARD-75 are unrated.
    static func migrateIfNeeded(storeAt url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            type: .sqlite, at: url)
        guard !model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) else { return }
        guard let from = (1..<currentVersion).last(where: {
            makeModel(version: $0).isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }) else { throw MigrationError.unknownVersion }

        for version in from..<currentVersion {
            let source = makeModel(version: version)
            let destination = makeModel(version: version + 1)
            let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: source, destinationModel: destination)
            let temporary = url.deletingLastPathComponent()
                .appending(path: "migrating-\(UUID().uuidString)-\(url.lastPathComponent)")
            let options: [AnyHashable: Any] = [NSPersistentHistoryTrackingKey: true as NSNumber]
            let manager = NSMigrationManager(sourceModel: source, destinationModel: destination)
            try manager.migrateStore(from: url, sourceType: NSSQLiteStoreType, options: options, with: mapping,
                                     toDestinationURL: temporary, destinationType: NSSQLiteStoreType,
                                     destinationOptions: options)
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: destination)
            try coordinator.replacePersistentStore(at: url, destinationOptions: options,
                                                   withPersistentStoreFrom: temporary, sourceOptions: options,
                                                   type: .sqlite)
            try coordinator.destroyPersistentStore(at: temporary, type: .sqlite, options: options)
            // Destroying empties the temporary store but leaves its files behind.
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(at: URL(filePath: temporary.path(percentEncoded: false) + suffix))
            }
        }
    }

    enum MigrationError: Error { case unknownVersion }

    /// A to-many relationship and its to-one inverse, both optional (CloudKit rule).
    private static func link(_ parent: NSEntityDescription, _ many: String, toMany child: NSEntityDescription,
                             _ one: String, deleteRule: NSDeleteRule) {
        let toMany = NSRelationshipDescription()
        toMany.name = many
        toMany.destinationEntity = child
        toMany.isOptional = true
        toMany.minCount = 0
        toMany.maxCount = 0
        toMany.deleteRule = deleteRule

        let toOne = NSRelationshipDescription()
        toOne.name = one
        toOne.destinationEntity = parent
        toOne.isOptional = true
        toOne.minCount = 0
        toOne.maxCount = 1
        toOne.deleteRule = .nullifyDeleteRule

        toMany.inverseRelationship = toOne
        toOne.inverseRelationship = toMany
        parent.properties.append(toMany)
        child.properties.append(toOne)
    }

    private static func attribute(_ name: String, _ type: NSAttributeType, default value: Any? = nil) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = true
        attribute.defaultValue = value
        return attribute
    }
}

@objc(HouseholdEntity)
final class HouseholdEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var createdAt: Date?
    @NSManaged var bookAddedJSON: String?
    @NSManaged var bookRemoved: String?
    @NSManaged var pantryItems: Set<PantryItemEntity>?
    @NSManaged var recipes: Set<RecipeEntity>?
    @NSManaged var planEntries: Set<PlanEntryEntity>?
    @NSManaged var batches: Set<BatchEntity>?
    @NSManaged var shoppingItems: Set<ShoppingItemEntity>?
}

@objc(PantryItemEntity)
final class PantryItemEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var location: String?
    @NSManaged var quantity: Double
    @NSManaged var unit: String?
    @NSManaged var useBy: Date?
    @NSManaged var source: String?
    @NSManaged var addedAt: Date?
    @NSManaged var barcode: String?
    @NSManaged var staple: String?
    @NSManaged var household: HouseholdEntity?

    var value: PantryItem {
        PantryItem(id: id ?? UUID(),
                   name: name ?? "",
                   location: location.flatMap(StorageLocation.init(rawValue:)) ?? .fridge,
                   quantity: quantity,
                   unit: unit.flatMap(PantryUnit.init(rawValue:)) ?? .count,
                   useBy: useBy,
                   source: source.flatMap(PantrySource.init(rawValue:)) ?? .manual,
                   addedAt: addedAt ?? .distantPast,
                   barcode: barcode,
                   staple: staple.flatMap(StapleStatus.init(rawValue:)))
    }

    func apply(_ item: PantryItem) {
        if id != item.id { id = item.id }
        name = item.name
        location = item.location.rawValue
        quantity = item.quantity
        unit = item.unit.rawValue
        useBy = item.useBy
        source = item.source.rawValue
        addedAt = item.addedAt
        barcode = item.barcode
        if staple != item.staple?.rawValue { staple = item.staple?.rawValue }
    }
}

@objc(RecipeEntity)
final class RecipeEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var title: String?
    @NSManaged var minutes: Int64
    @NSManaged var kcalPerServing: Int64
    @NSManaged var servings: Int64
    @NSManaged var ingredientsJSON: String?
    @NSManaged var methodJSON: String?
    @NSManaged var createdAt: Date?
    @NSManaged var rating: String?
    @NSManaged var mealTypes: String?
    @NSManaged var proteinG: Double
    @NSManaged var carbsG: Double
    @NSManaged var fatG: Double
    @NSManaged var household: HouseholdEntity?
    @NSManaged var planEntries: Set<PlanEntryEntity>?
    @NSManaged var batches: Set<BatchEntity>?

    var value: Recipe {
        let decoder = JSONDecoder()
        // Left-out ingredients are kept in the same list, flagged (Tommy, 10/12).
        let all = ingredientsJSON.flatMap { try? decoder.decode([Ingredient].self, from: Data($0.utf8)) } ?? []
        let ingredients = all.filter { $0.leftOut != true }
        let leftOut = all.filter { $0.leftOut == true }
        let method = methodJSON.flatMap { try? decoder.decode([String].self, from: Data($0.utf8)) } ?? []
        return Recipe(id: id ?? UUID(),
                      title: title ?? "",
                      minutes: minutes > 0 ? Int(minutes) : nil,
                      kcalPerServing: kcalPerServing > 0 ? Int(kcalPerServing) : nil,
                      servings: servings > 0 ? Int(servings) : 2,
                      ingredients: ingredients,
                      method: method,
                      rating: rating.flatMap(MealRating.init(rawValue:)),
                      mealTypes: mealTypes.map { MealType.parse($0.components(separatedBy: ",")) }.flatMap { $0.isEmpty ? nil : $0 },
                      proteinG: proteinG > 0 ? proteinG : nil,
                      carbsG: carbsG > 0 ? carbsG : nil,
                      fatG: fatG > 0 ? fatG : nil,
                      leftOut: leftOut.isEmpty ? nil : leftOut)
    }

    func apply(_ recipe: Recipe) {
        if id != recipe.id { id = recipe.id }
        title = recipe.title
        minutes = Int64(recipe.minutes ?? 0)
        kcalPerServing = Int64(recipe.kcalPerServing ?? 0)
        proteinG = recipe.proteinG ?? 0
        carbsG = recipe.carbsG ?? 0
        fatG = recipe.fatG ?? 0
        servings = Int64(recipe.servings)
        let encoder = JSONEncoder()
        let leftOut = (recipe.leftOut ?? []).map { var copy = $0; copy.leftOut = true; return copy }
        ingredientsJSON = (try? encoder.encode(recipe.ingredients + leftOut)).flatMap { String(data: $0, encoding: .utf8) }
        methodJSON = (try? encoder.encode(recipe.method)).flatMap { String(data: $0, encoding: .utf8) }
        // Planning a recipe again keeps its rating; clearing one goes through HouseholdStore.setRating.
        if let rated = recipe.rating { rating = rated.rawValue }
        if let types = recipe.mealTypes, !types.isEmpty { mealTypes = types.map(\.rawValue).joined(separator: ",") }
        if createdAt == nil { createdAt = .now }
    }
}

@objc(PlanEntryEntity)
final class PlanEntryEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var day: Date?
    @NSManaged var slot: String?
    @NSManaged var note: String?
    @NSManaged var cookedAt: Date?
    @NSManaged var household: HouseholdEntity?
    @NSManaged var recipe: RecipeEntity?

    var value: PlanEntry {
        PlanEntry(id: id ?? UUID(),
                  day: day ?? .distantPast,
                  slot: slot.flatMap(MealSlot.init(rawValue:)) ?? .dinner,
                  recipe: recipe?.value,
                  note: note,
                  cookedAt: cookedAt)
    }
}

@objc(BatchEntity)
final class BatchEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var day: Date?
    @NSManaged var location: String?
    @NSManaged var madeAt: Date?
    @NSManaged var createdAt: Date?
    @NSManaged var household: HouseholdEntity?
    @NSManaged var recipe: RecipeEntity?

    var value: Batch {
        Batch(id: id ?? UUID(), day: day ?? .distantPast, recipe: recipe?.value,
              location: location.flatMap(StorageLocation.init(rawValue:)) ?? .freezer,
              madeAt: madeAt, createdAt: createdAt ?? .distantPast)
    }
}

@objc(ShoppingItemEntity)
final class ShoppingItemEntity: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var quantity: Double
    @NSManaged var unit: String?
    @NSManaged var aisle: String?
    @NSManaged var note: String?
    @NSManaged var origin: String?
    @NSManaged var isDismissed: Bool
    @NSManaged var boughtAt: Date?
    @NSManaged var pantryItemID: UUID?
    @NSManaged var reminderID: String?
    @NSManaged var createdAt: Date?
    @NSManaged var household: HouseholdEntity?

    var value: ShoppingItem {
        ShoppingItem(id: id ?? UUID(),
                     name: name ?? "",
                     quantity: quantity > 0 ? quantity : nil,
                     unit: unit ?? "count",
                     aisle: aisle.flatMap(ShoppingAisle.init(rawValue:)) ?? .other,
                     note: note,
                     origin: origin.flatMap(ShoppingOrigin.init(rawValue:)) ?? .manual,
                     isDismissed: isDismissed,
                     boughtAt: boughtAt,
                     pantryItemID: pantryItemID,
                     reminderID: reminderID,
                     createdAt: createdAt ?? .distantPast)
    }

    func apply(_ item: ShoppingItem) {
        if id != item.id { id = item.id }
        name = item.name
        quantity = item.quantity ?? 0
        unit = item.unit
        aisle = item.aisle.rawValue
        note = item.note
        origin = item.origin.rawValue
        isDismissed = item.isDismissed
        boughtAt = item.boughtAt
        pantryItemID = item.pantryItemID
        reminderID = item.reminderID
        createdAt = item.createdAt
    }
}
