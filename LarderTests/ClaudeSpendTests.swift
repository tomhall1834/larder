import Foundation
import Testing
@testable import Larder

@Suite struct ClaudeSpendTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func freshLedger() -> ClaudeSpendLedger {
        let name = "ClaudeSpendTests-\(UUID().uuidString)"
        return ClaudeSpendLedger(defaults: UserDefaults(suiteName: name)!)
    }

    @Test func costUsesSonnetRates() {
        let usage = ClaudeSpend.Usage(inputTokens: 1_000_000, outputTokens: 100_000,
                                      cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        // $2 in + $1 out.
        #expect(ClaudeSpend.costMicros(usage, servedBy: ClaudeConfig.model) == 3_000_000)
    }

    @Test func costUsesHaikuRates() {
        let usage = ClaudeSpend.Usage(inputTokens: 1_000_000, outputTokens: 1_000_000,
                                      cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        // $0.10 in + $0.50 out.
        #expect(ClaudeSpend.costMicros(usage, servedBy: "claude-haiku-5-5") == 600_000)
    }

    @Test func lightCallsGoToHaiku() {
        for kind in [ClaudeSpend.Kind.foodLookup, .mealIdeas, .recipeAsk] {
            #expect(ClaudeConfig.model(for: kind) == "claude-haiku-5-5")
        }
        for kind in [ClaudeSpend.Kind.recipeDetail, .weekPlan, .fridgeScan, .foodPhoto, .training] {
            #expect(ClaudeConfig.model(for: kind) == "claude-sonnet-5-5")
        }
    }

    @Test func thinkingOffMatchesEachModel() {
        #expect(ClaudeClient.thinkingOff(for: "claude-haiku-5-5") == ["type": "disabled"])
        #expect(ClaudeClient.thinkingOff(for: "claude-sonnet-5-5") == ["type": "between_tools"])
        #expect(ClaudeClient.usesServerFallback("claude-sonnet-5-5"))
        #expect(!ClaudeClient.usesServerFallback("claude-haiku-5-5"))
    }

    @Test func fallbackModelIsPricedHigh() {
        let usage = ClaudeSpend.Usage(inputTokens: 1_000_000, outputTokens: 0,
                                      cacheCreationInputTokens: nil, cacheReadInputTokens: nil)
        #expect(ClaudeSpend.costMicros(usage, servedBy: "some-other-model") == 5_000_000)
    }

    @Test func costIsReadFromResponseBody() {
        let body = #"{"model":"claude-sonnet-5-5","usage":{"input_tokens":2000,"output_tokens":500},"content":[]}"#
        // 2000 × $2/M + 500 × $10/M = $0.009
        #expect(ClaudeSpend.cost(fromResponse: Data(body.utf8)) == 9_000)
        #expect(ClaudeSpend.cost(fromResponse: Data(#"{"type":"error"}"#.utf8)) == nil)
    }

    @Test func estimateAddsUpPerCallType() {
        let now = date(2026, 12, 15)
        let records: [ClaudeSpend.Record] = [
            .init(kind: .fridgeScan, costMicros: 10_000, at: date(2026, 12, 2)),
            .init(kind: .fridgeScan, costMicros: 20_000, at: date(2026, 12, 3)),
            .init(kind: .mealIdeas, costMicros: 5_000, at: date(2026, 12, 4)),
            .init(kind: .foodPhoto, costMicros: 7_000, at: date(2026, 12, 5)),
        ]
        let byKind = ClaudeSpend.byKind(records, now: now, calendar: calendar)
        #expect(byKind[.fridgeScan] == 0.03)
        #expect(byKind[.mealIdeas] == 0.005)
        #expect(byKind[.foodPhoto] == 0.007)
        #expect(ClaudeSpend.monthToDate(records, now: now, calendar: calendar) == 0.042)
    }

    @Test func resetsOnANewMonth() {
        let records: [ClaudeSpend.Record] = [
            .init(kind: .mealIdeas, costMicros: 4_000_000, at: date(2026, 11, 30)),
            .init(kind: .mealIdeas, costMicros: 100_000, at: date(2027, 1, 1)),
        ]
        #expect(ClaudeSpend.monthToDate(records, now: date(2026, 11, 30), calendar: calendar) == 4)
        #expect(ClaudeSpend.monthToDate(records, now: date(2027, 1, 1), calendar: calendar) == 0.1)
    }

    @Test func warnsAt80PercentAndStopsAtTheLimit() {
        #expect(ClaudeSpend.level(spent: 3.99, limit: 5) == .ok)
        #expect(ClaudeSpend.level(spent: 4, limit: 5) == .warning)
        #expect(ClaudeSpend.level(spent: 5, limit: 5) == .reached)
    }

    @Test func clientStopsBeforeCallingAtTheLimit() async {
        let ledger = freshLedger()
        ledger.add(.fridgeScan, costMicros: 5_000_000)
        var client = ClaudeClient()
        client.spend = ledger
        do {
            _ = try await client.jsonReply(.mealIdeas, system: "", text: "", schemaJSON: Data("{}".utf8))
            Issue.record("Expected the spend limit to stop the call")
        } catch {
            #expect(error == .spendLimitReached)
        }
    }

    @Test func ledgerKeepsOnlyRecentMonths() {
        let ledger = freshLedger()
        ledger.add(.foodPhoto, costMicros: 1, at: date(2026, 9, 10))
        ledger.add(.foodPhoto, costMicros: 2, at: date(2026, 12, 10))
        #expect(ledger.records().map(\.costMicros) == [2])
    }
}
