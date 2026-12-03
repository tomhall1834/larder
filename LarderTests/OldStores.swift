import CoreData
import Foundation
import Testing
@testable import Larder

/// Household stores as an older app version wrote them, for migration tests (LARD-75, LARD-79).
enum OldStores {
    /// A private and a shared store at `version`, with one cooked dinner per title, today.
    static func make(version: Int, in folder: URL, titles: [String]) throws {
        let model = HouseholdSchema.makeModel(version: version)
        let container = NSPersistentContainer(name: "Household", managedObjectModel: model)
        container.persistentStoreDescriptions = ["private", "shared"].map { scope in
            let description = NSPersistentStoreDescription(url: folder.appending(path: "Household-\(scope).sqlite"))
            description.shouldAddStoreAsynchronously = false
            description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
            return description
        }
        var loadError: Error?
        container.loadPersistentStores { _, error in if let error { loadError = error } }
        if let loadError { throw loadError }

        let context = container.viewContext
        let privateStore = try #require(container.persistentStoreCoordinator.persistentStores.first {
            $0.url?.lastPathComponent == "Household-private.sqlite"
        })
        let household = NSEntityDescription.insertNewObject(forEntityName: "Household", into: context)
        household.setValue(UUID(), forKey: "id")
        context.assign(household, to: privateStore)
        for (offset, title) in titles.enumerated() {
            let recipe = NSEntityDescription.insertNewObject(forEntityName: "Recipe", into: context)
            recipe.setValue(UUID(), forKey: "id")
            recipe.setValue(title, forKey: "title")
            recipe.setValue("[]", forKey: "ingredientsJSON")
            recipe.setValue("[\"Cook it.\"]", forKey: "methodJSON")
            recipe.setValue(household, forKey: "household")
            context.assign(recipe, to: privateStore)
            let entry = NSEntityDescription.insertNewObject(forEntityName: "PlanEntry", into: context)
            entry.setValue(UUID(), forKey: "id")
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: Calendar.current.startOfDay(for: .now))!
            entry.setValue(day, forKey: "day")
            entry.setValue("dinner", forKey: "slot")
            entry.setValue(Date.now, forKey: "cookedAt")
            entry.setValue(recipe, forKey: "recipe")
            entry.setValue(household, forKey: "household")
            context.assign(entry, to: privateStore)
        }
        try context.save()
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }
}
