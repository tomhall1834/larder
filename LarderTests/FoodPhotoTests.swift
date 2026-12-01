import Foundation
import SwiftData
import Testing
import UIKit
@testable import Larder

@MainActor
struct FoodPhotoTests {
    let wrap = PhotoEstimate(name: "Chicken wrap", components: ["tortilla"], nutrition: Nutrition(kcal: 540),
                             confidence: .medium, note: nil).candidate

    @Test func keptPhotoIsSmall() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        let data = try #require(FoodPhoto.jpeg(from: big))
        let image = try #require(UIImage(data: data))
        #expect(max(image.size.width, image.size.height) * image.scale <= FoodPhoto.maxLongEdge)
        #expect(data.count < 150_000)
    }

    @Test func onlyPhotoEstimatesKeepThePhoto() {
        let photo = Data([1, 2, 3])
        #expect(LogDraft(wrap).entry(meal: .lunch, photo: photo).photoJPEG == photo)
        let oats = LogDraft(CoFIDFood(code: "x", name: "Oats", kcal: 381).candidate)
        #expect(oats.entry(meal: .breakfast, photo: photo).photoJPEG == nil)
    }

    /// Meal photos and food logs are private: the shared household schema must never hold them.
    @Test func sharedHouseholdSchemaHasNoPhotoOrFoodLogFields() {
        let entities = HouseholdSchema.model.entities
        #expect(!entities.isEmpty)
        for entity in entities {
            #expect(!(entity.name ?? "").lowercased().contains("foodlog"), "\(entity.name ?? "") looks like a food log")
            for (name, attribute) in entity.attributesByName {
                let lowered = name.lowercased()
                #expect(!lowered.contains("photo") && !lowered.contains("image") && !lowered.contains("jpeg"),
                        "\(entity.name ?? "").\(name) looks like a photo field")
                #expect(attribute.attributeType != .binaryDataAttributeType || !attribute.allowsExternalBinaryDataStorage,
                        "\(entity.name ?? "").\(name) stores external binary data")
            }
        }
    }

    @Test func pruneClearsOldPhotosButKeepsTheEntries() throws {
        let container = PrivateStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let now = Date.now
        let old = LogDraft(wrap).entry(meal: .lunch, at: now.addingTimeInterval(-91 * 86_400), photo: Data([1]))
        let recent = LogDraft(wrap).entry(meal: .lunch, at: now.addingTimeInterval(-89 * 86_400), photo: Data([2]))
        context.insert(old)
        context.insert(recent)
        try context.save()

        #expect(FoodPhoto.prune(in: context, now: now) == 1)
        #expect(old.photoJPEG == nil)
        #expect(recent.photoJPEG == Data([2]))
        #expect(try context.fetchCount(FetchDescriptor<FoodLogEntry>()) == 2)
    }
}
