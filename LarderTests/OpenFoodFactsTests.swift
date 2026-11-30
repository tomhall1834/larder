import Foundation
import Testing
@testable import Larder

struct OpenFoodFactsTests {
    private func map(_ json: String, location: StorageLocation = .cupboard) throws(OpenFoodFacts.LookupError) -> PantryItem {
        try OpenFoodFacts.item(from: Data(json.utf8), barcode: "5000157024671", location: location)
    }

    @Test func mapsAFoundProductUsingStructuredQuantity() throws {
        let item = try map("""
        {"code":"5000157024671","status":1,"status_verbose":"product found",
         "product":{"product_name":"Baked Beanz","brands":"Heinz","quantity":"415 g",
                    "product_quantity":"415","product_quantity_unit":"g"}}
        """)
        #expect(item.name == "Baked Beanz")
        #expect(item.quantity == 415)
        #expect(item.unit == .g)
        #expect(item.source == .barcode)
        #expect(item.barcode == "5000157024671")
        #expect(item.location == .cupboard)
        #expect(item.useBy == nil)
    }

    @Test func prefersEnglishNameAndFallsBackToBrand() throws {
        #expect(try map(#"{"status":1,"product":{"product_name":"Lait demi-écrémé","product_name_en":"Semi-skimmed milk"}}"#).name
                == "Semi-skimmed milk")
        #expect(try map(#"{"status":1,"product":{"product_name":"  ","brands":"Yeo Valley, Organic"}}"#).name == "Yeo Valley")
        #expect(try map(#"{"status":1,"product":{}}"#).name == "")
    }

    @Test(arguments: [
        ("415 g", 415.0, PantryUnit.g),
        ("1L", 1.0, .l),
        ("1,5 l", 1.5, .l),
        ("4 x 125 g", 500.0, .g),
        ("75cl", 750.0, .ml),
        ("6 eggs", 6.0, .count),
        ("1 kg", 1.0, .kg),
    ])
    func parsesFreeTextQuantity(text: String, quantity: Double, unit: PantryUnit) throws {
        let item = try map(#"{"status":1,"product":{"product_name":"X","quantity":"\#(text)"}}"#)
        #expect(item.quantity == quantity)
        #expect(item.unit == unit)
    }

    @Test func noQuantityMeansOnePack() throws {
        let item = try map(#"{"status":1,"product":{"product_name":"Mystery","quantity":"big"}}"#)
        #expect(item.quantity == 1)
        #expect(item.unit == .pack)
    }

    @Test func numericStructuredQuantityWorks() throws {
        let item = try map(#"{"status":1,"product":{"product_name":"Milk","product_quantity":2272,"product_quantity_unit":"ml"}}"#)
        #expect(item.quantity == 2272)
        #expect(item.unit == .ml)
    }

    @Test func notFound() {
        #expect(throws: OpenFoodFacts.LookupError.notFound) {
            try map(#"{"code":"0000000000000","status":0,"status_verbose":"product not found"}"#)
        }
    }

    @Test func garbageIsBadResponse() {
        #expect(throws: OpenFoodFacts.LookupError.badResponse) { try map("<html>Too many requests</html>") }
    }

    @Test(arguments: [
        ("5000157024671", "5000157024671"),
        (" 5000 1570 24671 ", "5000157024671"),
        ("96385074", "96385074"),
        ("1234567", nil),
        ("123456789012345", nil),
        ("50001570246a1", nil),
        ("", nil),
    ] as [(String, String?)])
    func barcodeValidation(input: String, expected: String?) {
        #expect(OpenFoodFacts.normalisedBarcode(input) == expected)
    }
}
