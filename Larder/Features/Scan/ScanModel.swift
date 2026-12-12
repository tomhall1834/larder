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
    /// Every photo in this scan, in the order taken (LARD-96).
    private(set) var photos: [UIImage] = []
    /// The latest photo, shown at the top.
    var photo: UIImage? { photos.last }
    var items: [ScannedItem] = []
    private(set) var skipped = 0
    /// Photos still being read.
    private(set) var reading = 0
    /// Photos (or a video's frames) that couldn't be read, for "Try again".
    private(set) var failed: [[UIImage]] = []
    /// Videos in this scan; each also shows as one photo.
    private(set) var videos = 0
    private var lastError: String?

    private let service: any FridgeScanService
    private var tasks: [Task<Void, Never>] = []
    /// Changes on "Start again", so replies for an old scan are ignored.
    private var run = UUID()

    /// Scanning the spice rack (Tommy, 12/12): what's found goes in the rack as Have.
    let rack: Bool

    init(location: StorageLocation, rack: Bool = false, service: (any FridgeScanService)? = nil) {
        self.location = location
        self.rack = rack
        self.service = service ?? Self.defaultService(rack: rack)
    }

    static func defaultService(rack: Bool) -> any FridgeScanService {
        ClaudeFixtures.enabled("-LarderScanFixture") ? FixtureFridgeScanService() : ClaudeFridgeScanService(rack: rack)
    }

    var unsureCount: Int { items.filter { !$0.isConfident }.count }

    func scan(_ image: UIImage) { add([image]) }

    /// Reads each photo, at the same time, and adds what's found to the list. The same thing in
    /// two photos is added up.
    func add(_ images: [UIImage]) {
        for image in images { read([image]) }
        updatePhase()
    }

    /// A video (Tommy, 09/12): its frames go to Claude together, so a jar seen in three frames is
    /// one jar. The middle frame shows as its photo.
    func addVideo(frames: [UIImage]) {
        guard !frames.isEmpty else {
            lastError = "That video couldn't be read. Try a photo instead."
            updatePhase()
            return
        }
        videos += 1
        read(frames)
        updatePhase()
    }

    private func read(_ frames: [UIImage]) {
        photos.append(frames[frames.count / 2])
        // Spice jar labels are small, so a rack video's frames go at full size.
        let edge = frames.count > 1 && !rack ? ScanImage.frameLongEdge : ScanImage.maxLongEdge
        let jpegs = frames.compactMap { ScanImage.jpeg(from: $0, maxLongEdge: edge) }
        guard jpegs.count == frames.count else {
            failed.append(frames)
            lastError = frames.count > 1 ? "That video couldn't be read. Try another one." : "That photo couldn't be read. Try another one."
            return
        }
        reading += 1
        let location = location
        let service = service
        let run = run
        tasks.append(Task {
            do throws(FridgeScanError) {
                let result = jpegs.count == 1
                    ? try await service.scan(jpeg: jpegs[0], location: location)
                    : try await service.scan(frames: jpegs, location: location)
                guard run == self.run else { return }
                // Each photo's items stay where that photo was taken, so the fridge and then the
                // freezer can go in one scan. The picker sets where the next photo is.
                let found = result.items.map { item -> ScannedItem in
                    var copy = item
                    copy.location = copy.location ?? location
                    return copy
                }
                items = ScanMerge.merge(items, found)
                skipped += result.skipped
            } catch {
                guard run == self.run else { return }
                failed.append(frames)
                lastError = error.message
            }
            reading -= 1
            updatePhase()
        })
    }

    /// Reads the photos and videos that failed again.
    func retryFailed() {
        let again = failed
        failed = []
        for frames in again {
            let shown = frames[frames.count / 2]
            if let index = photos.firstIndex(where: { $0 === shown }) { photos.remove(at: index) }
            read(frames)
        }
        updatePhase()
    }

    private func updatePhase() {
        if !items.isEmpty || skipped > 0 {
            phase = .review
        } else if reading > 0 {
            phase = .scanning
        } else if photos.isEmpty {
            phase = .choosing
        } else if !failed.isEmpty {
            phase = .failed(lastError ?? FridgeScanError.unreadable.message)
        } else {
            phase = .failed(rack
                ? "Nothing found. Try again closer, with the labels facing the camera and the light on."
                : photos.count == 1
                ? "No food found in that photo. Try again with the door open and the light on."
                : "No food found in those photos. Try again with the door open and the light on.")
        }
    }

    /// Starts the scan again with no photos.
    func retake() {
        for task in tasks { task.cancel() }
        tasks = []
        run = UUID()
        photos = []
        items = []
        failed = []
        videos = 0
        skipped = 0
        reading = 0
        lastError = nil
        phase = .choosing
    }

    /// Where the items are, when they're not all in one place.
    var locations: Set<StorageLocation> { Set(items.map { $0.location ?? location }) }

    /// "Move all to the freezer": for a scan started on the wrong place.
    func moveAll(to place: StorageLocation) {
        for index in items.indices { items[index].location = place }
    }

    func update(_ item: ScannedItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    func remove(_ id: ScannedItem.ID) {
        items.removeAll { $0.id == id }
    }

    /// The names for the spice rack, without duplicates or unnamed jars.
    var stapleNames: [String] {
        var seen = Set<String>()
        return items.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(RecipeMatching.normalised($0)).inserted }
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
        location = item.location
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
