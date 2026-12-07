import Foundation

/// Several photos in one scan (LARD-96): each photo's items are added to the list, and the same
/// thing seen in two photos is added up (6 eggs + 4 eggs = 10 eggs; 500 g + 1 kg of rice = 1.5 kg).
/// Pure, so it's tested.
enum ScanMerge {
    static func merge(_ existing: [ScannedItem], _ new: [ScannedItem]) -> [ScannedItem] {
        var result = existing
        for item in new {
            let key = RecipeMatching.normalised(item.name)
            guard !key.isEmpty,
                  let index = result.firstIndex(where: {
                      RecipeMatching.normalised($0.name) == key && $0.location == item.location
                          && amount(item, in: $0.unit) != nil
                  }),
                  let added = amount(item, in: result[index].unit) else {
                result.append(item)
                continue
            }
            var merged = result[index]
            merged.quantity = PantryUnits.tidy(merged.quantity + added, unit: merged.unit.rawValue)
            merged.isConfident = merged.isConfident && item.isConfident
            merged.useByDays = [merged.useByDays, item.useByDays].compactMap { $0 }.min()
            merged.note = merged.note ?? item.note
            result[index] = merged
        }
        return result
    }

    /// The item's amount in `unit`, or nil if they don't add up (2 packs and 300 g).
    static func amount(_ item: ScannedItem, in unit: PantryUnit) -> Double? {
        item.unit == unit ? item.quantity : PantryUnits.convert(item.quantity, from: item.unit.rawValue, to: unit)
    }
}
