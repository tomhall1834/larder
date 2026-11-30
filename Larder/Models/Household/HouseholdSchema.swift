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

        let items = NSRelationshipDescription()
        items.name = "pantryItems"
        items.destinationEntity = item
        items.isOptional = true
        items.minCount = 0
        items.maxCount = 0 // to-many
        items.deleteRule = .cascadeDeleteRule

        let owner = NSRelationshipDescription()
        owner.name = "household"
        owner.destinationEntity = household
        owner.isOptional = true
        owner.minCount = 0
        owner.maxCount = 1
        owner.deleteRule = .nullifyDeleteRule

        items.inverseRelationship = owner
        owner.inverseRelationship = items
        household.properties.append(items)
        item.properties.append(owner)

        let model = NSManagedObjectModel()
        model.entities = [household, item]
        return model
    }()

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
