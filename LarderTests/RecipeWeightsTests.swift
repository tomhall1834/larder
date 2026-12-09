import Foundation
import Testing
import UIKit
@testable import Larder

/// Recipe amounts in grams or pounds, never packs (Tommy, 09/12), and videos in the larder scan.
@MainActor
struct RecipeWeightsTests {
    @Test func gramsStayGramsAndPacksBecomeWeights() {
        #expect(Ingredient(name: "Mushrooms", quantity: 200, unit: "g").recipeText(.metric) == "Mushrooms, 200 g")
        #expect(Ingredient(name: "Potatoes", quantity: 1.25, unit: "kg").recipeText(.metric) == "Potatoes, 1.3 kg")
        #expect(Ingredient(name: "Kidney beans", quantity: 1, unit: "tin").recipeText(.metric) == "Kidney beans, 400 g")
        #expect(Ingredient(name: "Tinned tuna", quantity: 2, unit: "tin").recipeText(.metric) == "Tinned tuna, 290 g")
        #expect(Ingredient(name: "Tinned chopped tomatoes", quantity: 1, unit: "count").recipeText(.metric) == "Tinned chopped tomatoes, 400 g")
        #expect(Ingredient(name: "Spinach", quantity: 0.5, unit: "pack").recipeText(.metric) == "Spinach, 100 g")
        #expect(Ingredient(name: "Coconut milk", quantity: 1, unit: "tin").recipeText(.metric) == "Coconut milk, 400 ml")
        #expect(Ingredient(name: "Butter beans", quantity: 1, unit: "tin").recipeText(.metric) == "Butter beans, 400 g")
    }

    @Test func otherAmountsReadAsBefore() {
        #expect(Ingredient(name: "Eggs", quantity: 4, unit: "count").recipeText(.imperial) == "Eggs, 4")
        #expect(Ingredient(name: "Olive oil", quantity: 1, unit: "tbsp").recipeText(.imperial) == "Olive oil, 1 tbsp")
        #expect(Ingredient(name: "Salt", quantity: nil).recipeText(.metric) == "Salt")
        // A pack of something with no usual size stays a pack rather than a guess.
        #expect(Ingredient(name: "Mystery thing", quantity: 1, unit: "pack").recipeText(.metric) == "Mystery thing, 1 pack")
    }

    @Test func poundsAndOunces() {
        #expect(Ingredient(name: "Mince", quantity: 500, unit: "g").recipeText(.imperial) == "Mince, 1 lb 2 oz")
        #expect(Ingredient(name: "Cheddar", quantity: 100, unit: "g").recipeText(.imperial) == "Cheddar, 3.5 oz")
        #expect(Ingredient(name: "Oats", quantity: 30, unit: "g").recipeText(.imperial) == "Oats, 1 oz")
        #expect(Ingredient(name: "Flour", quantity: 454, unit: "g").recipeText(.imperial) == "Flour, 1 lb")
        #expect(Ingredient(name: "Kidney beans", quantity: 1, unit: "tin").recipeText(.imperial) == "Kidney beans, 14 oz")
        // Liquids stay ml or l whichever is chosen.
        #expect(Ingredient(name: "Milk", quantity: 300, unit: "ml").recipeText(.imperial) == "Milk, 300 ml")
        #expect(Ingredient(name: "Stock", quantity: 1.5, unit: "l").recipeText(.imperial) == "Stock, 1.5 l")
        #expect(Ingredient(name: "Coconut milk", quantity: 1, unit: "tin").recipeText(.imperial) == "Coconut milk, 400 ml")
    }

    @Test func wholeVegIsHowManyNotAWeight() {
        #expect(Ingredient(name: "Onion", quantity: 300, unit: "g").recipeText(.metric) == "Onion, 2")
        #expect(Ingredient(name: "Red pepper", quantity: 160, unit: "g").recipeText(.imperial) == "Red pepper, 1")
        #expect(Ingredient(name: "Courgette", quantity: 100, unit: "g").recipeText(.metric) == "Courgette, 0.5")
        #expect(Ingredient(name: "Onions", quantity: 2, unit: "count").recipeText(.metric) == "Onions, 2")
        // Not whole ones: these keep their weight.
        #expect(Ingredient(name: "Roasted peppers from a jar", quantity: 100, unit: "g").recipeText(.metric) == "Roasted peppers from a jar, 100 g")
        #expect(Ingredient(name: "Cherry tomatoes", quantity: 150, unit: "g").recipeText(.metric) == "Cherry tomatoes, 150 g")
        #expect(Ingredient(name: "Frozen sliced peppers", quantity: 200, unit: "g").recipeText(.metric) == "Frozen sliced peppers, 200 g")
    }

    @Test func videoFramesSpreadThroughTheClip() {
        #expect(VideoFrames.times(seconds: 8, count: 4) == [1, 3, 5, 7])
        // A very short clip gives a frame a second at most.
        #expect(VideoFrames.times(seconds: 2, count: 8).count == 2)
    }

    @Test func aVideoIsReadOnceAsOnePhoto() async {
        let model = ScanModel(location: .fridge, service: FixtureFridgeScanService(delay: .zero))
        let frame = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }
        model.addVideo(frames: [frame, frame, frame])
        for _ in 0..<400 where model.reading > 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(model.phase == .review)
        #expect(model.photos.count == 1)
        #expect(model.videos == 1)
        // Read together, so the chicken in three frames is still six thighs.
        #expect(model.items.first { $0.name == "Chicken thighs" }?.quantity == 6)
        #expect(ScanView.countText(photos: 0, videos: 1) == "1 video")
        #expect(ScanView.countText(photos: 2, videos: 1) == "2 photos, 1 video")
    }
}
