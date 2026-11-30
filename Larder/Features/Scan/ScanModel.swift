import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class ScanModel {
    enum Phase: Equatable {
        case choosing
        case scanning
        case review
        case failed(String)
    }

    var location: StorageLocation
    private(set) var phase: Phase = .choosing
    private(set) var photo: UIImage?
    var items: [ScannedItem] = []
    private(set) var skipped = 0

    private let service: any FridgeScanService
    private var task: Task<Void, Never>?

    init(location: StorageLocation, service: (any FridgeScanService)? = nil) {
        self.location = location
        self.service = service ?? Self.defaultService
    }

    static var defaultService: any FridgeScanService {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-LarderScanFixture") { return FixtureFridgeScanService() }
        #endif
        return ClaudeFridgeScanService()
    }

    var unsureCount: Int { items.filter { !$0.isConfident }.count }

    func scan(_ image: UIImage) {
        photo = image
        guard let jpeg = ScanImage.jpeg(from: image) else {
            phase = .failed("That photo couldn't be read. Try another one.")
            return
        }
        phase = .scanning
        task?.cancel()
        let location = location
        let service = service
        task = Task {
            do throws(FridgeScanError) {
                let result = try await service.scan(jpeg: jpeg, location: location)
                guard !Task.isCancelled else { return }
                items = result.items
                skipped = result.skipped
                phase = result.items.isEmpty && result.skipped == 0
                    ? .failed("No food found in that photo. Try again with the door open and the light on.")
                    : .review
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.message)
            }
        }
    }

    func retake() {
        task?.cancel()
        photo = nil
        items = []
        skipped = 0
        phase = .choosing
    }

    func update(_ item: ScannedItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    func remove(_ id: ScannedItem.ID) {
        items.removeAll { $0.id == id }
    }

    /// Items ready for the pantry, all in the location chosen at the top.
    func pantryItems(now: Date = .now) -> [PantryItem] {
        items.map { $0.pantryItem(location: location, now: now) }
    }
}

extension ScannedItem {
    /// Applies edits made in the shared item editor.
    mutating func apply(_ item: PantryItem, scanLocation: StorageLocation,
                        now: Date = .now, calendar: Calendar = .current) {
        name = item.name
        location = item.location == scanLocation ? nil : item.location
        quantity = item.quantity
        unit = item.unit
        isConfident = true // the person has checked it
        useByDays = item.useBy.map {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day ?? 0
        }
    }

    var chipLabel: String {
        let amount: String
        switch unit {
        case .count: amount = quantity == 1 ? "" : " ×\(quantity.formatted(.number.precision(.fractionLength(0...1))))"
        default: amount = " · " + PantryItem(name: name, location: .fridge, quantity: quantity, unit: unit).quantityText
        }
        return name + amount + (isConfident ? "" : " ?")
    }
}
