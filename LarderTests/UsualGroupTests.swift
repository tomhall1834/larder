import Foundation
import Testing
@testable import Larder

/// Log food's usuals in groups (Tommy, 14/12).
struct UsualGroupTests {
    private func usual(_ name: String, _ kind: UsualKind = .snack, amount: String? = nil, times: Int = 0) -> Usual {
        let usual = Usual(name: name, kind: kind, nutrition: Nutrition(kcal: 100, protein: 0, carbs: 0, fat: 0), amount: amount)
        usual.timesLogged = times
        return usual
    }

    @Test func namesAndAmountsPickTheGroup() {
        #expect(usual("Flat white").group == .drinks)
        #expect(usual("Coke Zero").group == .drinks)
        #expect(usual("Sparkling thing", amount: "330 ml").group == .drinks)
        #expect(usual("Bananas").group == .fruit)
        #expect(usual("Blueberries").group == .fruit)
        #expect(usual("Protein bar").group == .snacks)
        #expect(usual("Salted crisps").group == .snacks)
        #expect(usual("Peanut butter").group == .misc)
        #expect(usual("Whey protein").group == .misc)
        #expect(usual("Something new").group == .snacks)
        #expect(usual("Chicken stir fry", .meal).group == .meals)
        #expect(usual("Weekday breakfast", .combo).group == .meals)
    }

    @Test func aPickedGroupWins() {
        let item = usual("Flat white")
        item.groupRaw = UsualGroup.misc.rawValue
        #expect(item.group == .misc)
    }

    @Test func snacksPutDrinksFirstAndMealsLast() {
        let all = [usual("Stir fry", .meal), usual("Apple"), usual("Latte", times: 1), usual("Tea", times: 5), usual("Crisps")]
        let shelves = UsualBook.shelves(all, for: .snack)
        #expect(shelves.map(\.group) == [.drinks, .fruit, .snacks, .meals])
        #expect(shelves[0].usuals.map(\.name) == ["Tea", "Latte"])
        #expect(UsualBook.shelves(all, for: .dinner).first?.group == .meals)
    }

    @Test func theDraftKeepsAPickedGroup() {
        let item = usual("Flat white")
        var draft = UsualDraft(item)
        #expect(draft.group == nil)
        draft.group = .fruit
        draft.kcal = 100
        draft.apply(to: item)
        #expect(item.groupRaw == "fruit")
    }
}

/// Drinks come back in ml from Claude and Open Food Facts (Tommy, 14/12).
struct DrinkUnitTests {
    @Test func claudeCallingADrinkGramsIsCorrected() throws {
        let reply = #"{"foods":[{"name":"Oat latte","portion":"1 medium cup","portion_g":350,"unit":"g","kcal_per_100":45,"protein_per_100":1,"carbs_per_100":6,"fat_per_100":1.5,"confidence":"medium"},{"name":"Sourdough bread","portion":"1 slice","portion_g":50,"unit":"g","kcal_per_100":250,"protein_per_100":9,"carbs_per_100":48,"fat_per_100":1.5,"confidence":"high"},{"name":"Tea cake","portion":"1 teacake","portion_g":60,"unit":"g","kcal_per_100":300,"protein_per_100":8,"carbs_per_100":50,"fat_per_100":6,"confidence":"high"}]}"#
        let foods = try FoodLookupParser.parse(reply)
        #expect(foods[0].amount == .per100(unit: "ml"))
        #expect(foods[0].detail?.contains("350 ml") == true)
        #expect(foods[1].amount == .per100(unit: "g"))
        #expect(foods[2].amount == .per100(unit: "g"))
    }

    @Test func portionsAndNamesSpotDrinks() {
        #expect(FoodLookupParser.isDrink(name: "Something fizzy", portion: "1 bottle"))
        #expect(FoodLookupParser.isDrink(name: "Semi-skimmed milk", portion: nil))
        #expect(!FoodLookupParser.isDrink(name: "Milk chocolate", portion: "1 bar"))
        #expect(!FoodLookupParser.isDrink(name: "Tuna", portion: "1 can"))
    }

    @Test func openFoodFactsDrinksArePerMillilitre() throws {
        let cola: [String: Any] = ["product_name": "Cola Zero", "quantity": "330 ml",
                                   "nutriments": ["energy-kcal_100g": 0.3, "proteins_100g": 0]]
        #expect(try OpenFoodFacts.candidate(product: cola, source: .search).amount == .per100(unit: "ml"))
        let oats: [String: Any] = ["product_name": "Porridge oats", "quantity": "1 kg",
                                   "nutriments": ["energy-kcal_100g": 375]]
        #expect(try OpenFoodFacts.candidate(product: oats, source: .search).amount == .per100(unit: "g"))
    }
}
