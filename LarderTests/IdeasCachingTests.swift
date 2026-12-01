import Foundation
import Testing
@testable import Larder

/// LARD-69: saved meal ideas, and streaming.
@MainActor
@Suite struct IdeasCachingTests {
    /// Counts requests and hands back the fixture ideas straight away.
    final class CountingService: MealIdeasService, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        var calls: Int { lock.withLock { _calls } }

        func ideas(for request: IdeasRequest,
                   onIdea: @escaping @Sendable (Recipe) async -> Void) async throws(MealIdeasError) -> IdeasParseResult {
            lock.withLock { _calls += 1 }
            return try await FixtureMealIdeasService(delay: .zero).ideas(for: request, onIdea: onIdea)
        }
    }

    private func pantry() -> [PantryItem] {
        [PantryItem(name: "Chicken thighs", location: .fridge, quantity: 6, useBy: .now.addingTimeInterval(86_400)),
         PantryItem(name: "Spinach", location: .fridge, quantity: 1, unit: .pack)]
    }

    private func makeModel(_ service: CountingService) -> IdeasModel {
        let defaults = UserDefaults(suiteName: "IdeasCachingTests-\(UUID().uuidString)")!
        return IdeasModel(service: service, cache: IdeasCache(file: nil), spend: ClaudeSpendLedger(defaults: defaults))
    }

    /// Waits for the model to finish loading.
    private func settle(_ model: IdeasModel) async {
        for _ in 0..<200 where model.isLoading { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func noCallWhenThePantryMatches() async {
        let service = CountingService()
        let first = makeModel(service)
        first.open(pantry: pantry())
        await settle(first)
        #expect(service.calls == 1)
        #expect(first.ideas.count == 3)

        // Same pantry again (e.g. after relaunch, sharing the saved file): no call.
        first.open(pantry: pantry())
        await settle(first)
        #expect(service.calls == 1)
    }

    @Test func savedIdeasAreReusedAcrossLaunches() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ideas-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let service = CountingService()
        let spend = ClaudeSpendLedger(defaults: UserDefaults(suiteName: "IdeasCachingTests-\(UUID().uuidString)")!)
        let items = pantry()

        let first = IdeasModel(service: service, cache: IdeasCache(file: file), spend: spend)
        first.open(pantry: items)
        await settle(first)

        let second = IdeasModel(service: service, cache: IdeasCache(file: file), spend: spend)
        second.open(pantry: items)
        #expect(service.calls == 1)
        #expect(second.ideas.map(\.title) == first.ideas.map(\.title))
        #expect(ClaudeSpend.reused(.mealIdeas, in: spend.records(), now: .now).count == 1)
    }

    @Test func callsAfterAnItemIsAddedOrRemoved() async {
        let service = CountingService()
        let model = makeModel(service)
        var items = pantry()
        model.open(pantry: items)
        await settle(model)

        items.append(PantryItem(name: "Eggs", location: .fridge, quantity: 6))
        model.open(pantry: items)
        #expect(model.pantryChanged) // old ideas shown with the notice while it refreshes
        await settle(model)
        #expect(service.calls == 2)
        #expect(!model.pantryChanged)

        items.removeFirst()
        model.open(pantry: items)
        await settle(model)
        #expect(service.calls == 3)
    }

    @Test func quantityEditsDontCountAsAChange() {
        var items = pantry()
        let before = PantryFingerprint.of(items)
        items[0].quantity = 3
        #expect(PantryFingerprint.of(items) == before)
        items[0].useBy = .now.addingTimeInterval(5 * 86_400)
        #expect(PantryFingerprint.of(items) != before)
    }

    @Test func refreshAlwaysCalls() async {
        let service = CountingService()
        let model = makeModel(service)
        model.open(pantry: pantry())
        await settle(model)
        model.refresh(pantry: pantry())
        await settle(model)
        model.refresh(pantry: pantry())
        await settle(model)
        #expect(service.calls == 3)
    }

    @Test func keepsTheLastFiveSets() {
        let cache = IdeasCache(file: nil)
        for index in 0..<7 {
            cache.save([], pantry: "p\(index)", filters: [], servings: 2, now: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(cache.entries.map(\.pantry) == ["p2", "p3", "p4", "p5", "p6"])
    }

    @Test func streamingShowsTheFirstIdeaBeforeTheLastArrives() {
        // The fixture reply cut off partway through the second meal.
        let full = FixtureMealIdeasService.reply
        let cut = full.range(of: "Spinach & cheddar")!.upperBound
        var reader = IdeasStreamReader(pantryIDs: [:], servings: 2)
        let early = reader.read(String(full[..<cut]))
        #expect(early.map(\.title) == ["Chicken, leek & mushroom pie"])
        let rest = reader.read(full)
        #expect(rest.map(\.title) == ["Spinach & cheddar frittata", "Creamy chicken & spinach pasta"])
        #expect(reader.read(full).isEmpty) // nothing twice
    }

    @Test func streamParserIgnoresBracesInsideStrings() {
        let text = #"{"ideas":[{"title":"Odd {name} [x]","method":["a \"}\" b"]},{"title":"Two""#
        let objects = IdeasStream.completeIdeaObjects(in: text)
        #expect(objects.count == 1)
        #expect(objects.first?.contains("Odd {name} [x]") == true)
    }

    @Test func eventStreamGivesTextAndUsage() {
        var events = SSEAccumulator()
        for line in [
            #"data: {"type":"message_start","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":900,"cache_read_input_tokens":600,"output_tokens":1}}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"{\"ideas\":"}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"[]}"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":40}}"#,
        ] { events.consume(line: line) }
        #expect(events.text == #"{"ideas":[]}"#)
        #expect(events.stopReason == "end_turn")
        #expect(events.usage?.outputTokens == 40)
        #expect(events.usage?.cacheReadInputTokens == 600)
        // 900 × $2/M + 600 × 0.1 × $2/M + 40 × $10/M = $0.00232
        #expect(events.costMicros == 2_320)
    }
}
