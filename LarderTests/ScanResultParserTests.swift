import Foundation
import Testing
@testable import Larder

struct ScanResultParserTests {
    @Test func parsesAGoodReply() throws {
        let result = try ScanResultParser.parse(FixtureFridgeScanService.reply)
        #expect(result.items.count == 9)
        #expect(result.skipped == 0)

        let chicken = try #require(result.items.first)
        #expect(chicken.name == "Chicken thighs")
        #expect(chicken.quantity == 6)
        #expect(chicken.unit == .count)
        #expect(chicken.isConfident)
        #expect(chicken.useByDays == 1)

        let tub = try #require(result.items.last)
        #expect(!tub.isConfident)
        #expect(tub.useByDays == nil)
        #expect(tub.note == "Top right, no label visible")
    }

    @Test func keepsGoodEntriesAndCountsBadOnesInAPartialReply() throws {
        let reply = """
        {"items":[
          {"name":"Milk","quantity":2,"unit":"l","confidence":"high","use_by_days":5,"note":null},
          {"name":"   ","quantity":1,"unit":"count","confidence":"high","use_by_days":null,"note":null},
          {"quantity":3,"unit":"count"},
          "just a string",
          {"name":"Yoghurt","quantity":-4,"unit":"tubs","confidence":"LOW","use_by_days":9000,"note":""},
          {"name":"Butter","quantity":true,"unit":"pack","use_by_days":"soon"}
        ]}
        """
        let result = try ScanResultParser.parse(reply)
        #expect(result.items.map(\.name) == ["Milk", "Yoghurt", "Butter"])
        #expect(result.skipped == 3)

        let yoghurt = result.items[1]
        #expect(yoghurt.quantity == 1)        // negative → default
        #expect(yoghurt.unit == .count)       // unknown unit → count
        #expect(!yoghurt.isConfident)
        #expect(yoghurt.useByDays == nil)     // out of range dropped
        #expect(yoghurt.note == nil)          // empty note dropped

        let butter = result.items[2]
        #expect(butter.quantity == 1)         // bool isn't a number
        #expect(butter.useByDays == nil)
        #expect(butter.isConfident)           // missing confidence counts as sure
    }

    @Test func toleratesACodeFence() throws {
        let reply = "```json\n{\"items\":[{\"name\":\"Eggs\",\"quantity\":6,\"unit\":\"count\",\"confidence\":\"high\",\"use_by_days\":14,\"note\":null}]}\n```"
        #expect(try ScanResultParser.parse(reply).items.map(\.name) == ["Eggs"])
    }

    @Test func trimsAndCapsLongNames() throws {
        let long = String(repeating: "a", count: 200)
        let result = try ScanResultParser.parse("{\"items\":[{\"name\":\"  \(long)  \"}]}")
        #expect(result.items.first?.name.count == ScanResultParser.maxNameLength)
    }

    @Test func emptyListIsValid() throws {
        #expect(try ScanResultParser.parse("{\"items\":[]}") == ScanParseResult(items: [], skipped: 0))
    }

    @Test(arguments: [
        "",
        "I can see chicken, leeks and cheese.",
        "{\"items\":[{\"name\":\"Milk\"",           // truncated
        "[{\"name\":\"Milk\"}]",                      // array, not object
        "null",
    ])
    func garbageIsNotJSON(reply: String) {
        #expect(throws: ScanParseError.notJSON) { try ScanResultParser.parse(reply) }
    }

    @Test(arguments: ["{}", "{\"items\":\"Milk\"}", "{\"things\":[]}"])
    func wrongShapeIsMissingItems(reply: String) {
        #expect(throws: ScanParseError.missingItems) { try ScanResultParser.parse(reply) }
    }

    @Test func convertsToPantryItemWithUseByDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 18)))
        let scanned = ScannedItem(name: "Leeks", quantity: 2, unit: .count, isConfident: true, useByDays: 3)

        let item = scanned.pantryItem(location: .fridge, now: now, calendar: calendar)
        #expect(item.location == .fridge)
        #expect(item.source == .scan)
        #expect(item.useBy == calendar.date(from: DateComponents(year: 2026, month: 12, day: 3)))

        var moved = scanned
        moved.location = .freezer
        #expect(moved.pantryItem(location: .fridge, now: now, calendar: calendar).location == .freezer)
    }
}

struct ClaudeReplyTests {
    private func response(_ json: String) -> Data { Data(json.utf8) }

    @Test func joinsTextBlocksAndSkipsThinking() throws {
        let data = response("""
        {"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{\\"items\\":"},{"type":"text","text":"[]}"}]}
        """)
        #expect(try ClaudeClient.replyText(from: data) == "{\"items\":[]}")
    }

    @Test func refusalAndTruncationAreErrors() {
        #expect(throws: ClaudeError.refused) {
            try ClaudeClient.replyText(from: response("{\"stop_reason\":\"refusal\",\"content\":[]}"))
        }
        #expect(throws: ClaudeError.truncated) {
            try ClaudeClient.replyText(from: response("{\"stop_reason\":\"max_tokens\",\"content\":[{\"type\":\"text\",\"text\":\"{\\\"items\\\":[\"}]}"))
        }
    }

    @Test func nonMessageBodyIsBadResponse() {
        #expect(throws: ClaudeError.badResponse) { try ClaudeClient.replyText(from: response("<html>")) }
    }

    @Test func schemaFileIsValidJSONAndStrict() throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "fridge-scan.schema", withExtension: "json")
            ?? Bundle.main.url(forResource: "fridge-scan.schema", withExtension: "json"))
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(schema["additionalProperties"] as? Bool == false)
    }
}

private final class BundleToken {}
