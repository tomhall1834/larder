import Foundation
import SwiftData
import UIKit

/// The meal photo kept with a photo-estimated food log entry.
/// Small on purpose: 800 px on the long edge at JPEG quality 0.5, enough for the card on an
/// unfolded screen. Usually 60–150 KB (busy photos are the larger end), so three a day for
/// `keepDays` is at most about 40 MB.
enum FoodPhoto {
    static let maxLongEdge: CGFloat = 800
    static let quality: CGFloat = 0.5
    /// Photos older than this are removed; the entry and its calories stay.
    static let keepDays = 90

    static func jpeg(from image: UIImage) -> Data? {
        ScanImage.jpeg(from: image, maxLongEdge: maxLongEdge, quality: quality)
    }

    /// Clears photos on entries logged more than `keepDays` ago. Returns how many it cleared.
    @MainActor
    @discardableResult
    static func prune(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> Int {
        guard let cutoff = calendar.date(byAdding: .day, value: -keepDays, to: now) else { return 0 }
        let old = FetchDescriptor<FoodLogEntry>(predicate: #Predicate { $0.loggedAt < cutoff })
        guard let entries = try? context.fetch(old) else { return 0 }
        var cleared = 0
        for entry in entries where entry.photoJPEG != nil {
            entry.photoJPEG = nil
            cleared += 1
        }
        if cleared > 0 { try? context.save() }
        return cleared
    }
}
