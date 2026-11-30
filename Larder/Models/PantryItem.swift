import Foundation
import SwiftData

enum StorageLocation: String, Codable, CaseIterable {
    case fridge, freezer, cupboard
}

// CloudKit-compatible: every property has a default, no unique constraints.
@Model
final class PantryItem {
    var name: String = ""
    var locationRaw: String = StorageLocation.fridge.rawValue
    var quantity: String = ""      // free text from scans, e.g. "about 900 g"
    var useBy: Date?
    var addedAt: Date = Date.now
    var barcode: String?

    var location: StorageLocation {
        get { StorageLocation(rawValue: locationRaw) ?? .fridge }
        set { locationRaw = newValue.rawValue }
    }

    init(name: String, location: StorageLocation, quantity: String = "", useBy: Date? = nil) {
        self.name = name
        self.locationRaw = location.rawValue
        self.quantity = quantity
        self.useBy = useBy
    }
}
