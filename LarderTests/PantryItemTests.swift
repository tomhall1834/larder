import Testing
@testable import Larder

@Test func locationRoundTrips() {
    let item = PantryItem(name: "Leeks", location: .fridge)
    item.location = .freezer
    #expect(item.location == .freezer)
}
