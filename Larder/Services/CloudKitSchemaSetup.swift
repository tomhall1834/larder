import CoreData
import OSLog
import SwiftData

/// Fills in iCloud's Development schema with every record type and field before it's deployed to
/// Production (Tommy's OK, 14/12). CloudKit only learns a field when a record with it syncs, so
/// fields that are still empty everywhere (the household's recipe book, say) would be missing.
/// Debug builds only, run once on a phone signed in to iCloud by launching with
/// `-InitCloudKitSchema`. It works on throwaway store files, never on the real data: Core Data
/// uploads one sample record of each type and deletes it again.
enum CloudKitSchemaSetup {
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "CloudKitSchema")

    @MainActor
    static func runIfAsked() {
        #if DEBUG && CLOUDKIT
        guard ProcessInfo.processInfo.arguments.contains("-InitCloudKitSchema") else { return }
        let household = HouseholdStore.cloudKitContainerID, privateID = PrivateStore.cloudKitContainerID
        nonisolated(unsafe) let householdModel = HouseholdSchema.model
        nonisolated(unsafe) let privateModel = NSManagedObjectModel.makeManagedObjectModel(for: PrivateStore.modelTypes)
        Task.detached(priority: .utility) {
            initialise(model: householdModel, name: "Household", container: household)
            if let privateModel {
                initialise(model: privateModel, name: "Private", container: privateID)
            } else {
                log.error("CloudKit schema: couldn't build the private model")
            }
        }
        #endif
    }

    #if DEBUG && CLOUDKIT
    private static func initialise(model: NSManagedObjectModel, name: String, container identifier: String) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "schema-setup-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let description = NSPersistentStoreDescription(url: folder.appending(path: "\(name).sqlite"))
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: identifier)
        let container = NSPersistentCloudKitContainer(name: "SchemaSetup\(name)", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError {
            log.error("CloudKit schema \(name, privacy: .public): store failed: \(loadError.localizedDescription, privacy: .public)")
            return
        }
        do {
            try container.initializeCloudKitSchema(options: [])
            log.notice("CloudKit schema \(name, privacy: .public): done")
        } catch {
            log.error("CloudKit schema \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
    #endif
}
