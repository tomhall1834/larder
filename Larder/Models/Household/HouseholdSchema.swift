import CoreData

/// The shared household Core Data model, built in code so it's easy to review.
///
/// CloudKit rules (docs/decisions.md): every attribute optional or defaulted,
/// no unique constraints, every relationship optional with an inverse.
/// Everything household-owned hangs off `Household`, so sharing that one
/// object puts the whole pantry in the same CloudKit share zone.
enum HouseholdSchema {
    nonisolated(unsafe) static let model: NSManagedObjectModel = {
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

        let model = NSManagedObjectModel()
        model.entities = [household, item, recipe, entry, shopping]
        return model
    }()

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
    @NSManaged var pantryItems: Set<PantryItemEntity>?
    @NSManaged var recipes: Set<RecipeEntity>?
    @NSManaged var planEntries: Set<PlanEntryEntity>?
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
                   barcode: barcode)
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
    @NSManaged var household: HouseholdEntity?
    @NSManaged var planEntries: Set<PlanEntryEntity>?

    var value: Recipe {
        let decoder = JSONDecoder()
        let ingredients = ingredientsJSON.flatMap { try? decoder.decode([Ingredient].self, from: Data($0.utf8)) } ?? []
        let method = methodJSON.flatMap { try? decoder.decode([String].self, from: Data($0.utf8)) } ?? []
        return Recipe(id: id ?? UUID(),
                      title: title ?? "",
                      minutes: minutes > 0 ? Int(minutes) : nil,
                      kcalPerServing: kcalPerServing > 0 ? Int(kcalPerServing) : nil,
                      servings: servings > 0 ? Int(servings) : 2,
                      ingredients: ingredients,
                      method: method)
    }

    func apply(_ recipe: Recipe) {
        if id != recipe.id { id = recipe.id }
        title = recipe.title
        minutes = Int64(recipe.minutes ?? 0)
        kcalPerServing = Int64(recipe.kcalPerServing ?? 0)
        servings = Int64(recipe.servings)
        let encoder = JSONEncoder()
        ingredientsJSON = (try? encoder.encode(recipe.ingredients)).flatMap { String(data: $0, encoding: .utf8) }
        methodJSON = (try? encoder.encode(recipe.method)).flatMap { String(data: $0, encoding: .utf8) }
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
