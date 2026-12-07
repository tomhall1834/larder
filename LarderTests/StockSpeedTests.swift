import Foundation
import Testing
@testable import Larder

/// How long drafting from what's in takes with a big larder (LARD-98).
@MainActor
@Suite struct StockSpeedTests {
    @Test func draftingFromABigLarderIsQuick() {
        let names = ["Chicken breast", "Chicken thighs", "Eggs", "Rice", "Onions", "Garlic", "Leeks", "Mushrooms", "Spinach",
                     "Cheddar", "Milk", "Butter", "Double cream", "Pasta", "Tinned tomatoes", "Chickpeas", "Lentils",
                     "Carrots", "Potatoes", "Peppers", "Courgette", "Broccoli", "Bacon", "Sausages", "Mince", "Salmon",
                     "Cod", "Prawns", "Yoghurt", "Feta", "Halloumi", "Tortilla wraps", "Bread", "Oats", "Bananas",
                     "Apples", "Lemons", "Limes", "Coriander", "Parsley", "Ginger", "Soy sauce", "Coconut milk",
                     "Stock cubes", "Frozen peas", "Sweetcorn", "Kidney beans", "Black beans", "Noodles", "Pesto"]
        let pantry = (names + names.map { $0 + " (spare)" }).map { PantryItem(name: $0, location: .fridge, quantity: 500, unit: .g) }
        let start = Date.now
        let week = WeekPlan.days(from: start)
        let days = week.flatMap { day in [MealSlot.breakfast, .lunch, .dinner].map { DraftDay(day: day, slot: $0) } }
        let candidates = RecipeBook.bundled.map { (recipe: $0, reason: DraftReason.book) }
        _ = StockPlanner.fill(days, candidates: candidates, pantry: pantry, servings: 2, exclude: [])
        let seconds = Date.now.timeIntervalSince(start)
        print("STOCKSPEED \(seconds)")
        #expect(seconds < 1.5) // was 4 s before the name cache
    }
}
