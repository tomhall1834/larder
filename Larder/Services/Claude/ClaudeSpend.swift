import Foundation
import os

/// The monthly Claude spend limit (LARD-68), modelled on Day Skipper's tutor limit.
/// Amounts are US dollars, as Anthropic bills. Kept on this phone only (UserDefaults, never iCloud).
enum ClaudeSpend {
    static let limitKey = "claudeMonthlyLimitUSD"
    static let defaultLimit: Double = 5
    static let limitChoices: [Double] = [1, 2, 5, 10, 20, 50]
    /// Warn once this share of the limit is used.
    static let warningShare = 0.8

    /// What a call was for, so Settings can show where the money went.
    enum Kind: String, Codable, CaseIterable, Sendable {
        case fridgeScan, mealIdeas, recipeDetail, foodPhoto, recipeAsk, weekPlan, training, foodLookup, recipeImport

        var title: String {
            switch self {
            case .fridgeScan: "Fridge scans"
            case .mealIdeas: "Meal ideas"
            case .recipeDetail: "Full recipes"
            case .foodPhoto: "Meal photos"
            case .recipeAsk: "Asked recipes"
            case .weekPlan: "Week plans"
            case .training: "Exercise sessions"
            case .foodLookup: "Food lookups"
            case .recipeImport: "Recipe imports"
            }
        }
    }

    struct Record: Codable, Hashable, Sendable {
        let kind: Kind
        let costMicros: Int
        let at: Date
        /// True when saved results were shown instead of calling Claude (LARD-69). Costs nothing.
        var reused: Bool? = nil
    }

    /// Calls saved this month by reusing results, and roughly what they'd have cost
    /// (the average of this month's real calls of that kind).
    static func reused(_ kind: Kind, in records: [Record], now: Date, calendar: Calendar = .current) -> (count: Int, dollars: Double) {
        let month = thisMonth(records, now: now, calendar: calendar).filter { $0.kind == kind }
        let saved = month.filter { $0.reused == true }.count
        let paid = month.filter { $0.reused != true }
        guard !paid.isEmpty else { return (saved, 0) }
        let average = Double(paid.reduce(0) { $0 + $1.costMicros }) / Double(paid.count)
        return (saved, average * Double(saved) / 1_000_000)
    }

    /// Price per million tokens, in dollars.
    struct Rates: Hashable, Sendable {
        let inputPerMillion: Double
        let outputPerMillion: Double

        /// Sonnet 5.5, Larder's model (same table as Day Skipper's ClaudeClient).
        static let sonnet = Rates(inputPerMillion: 2, outputPerMillion: 10)
        /// Haiku 5.5, for prompts up to 100,000 tokens (Larder's are a few thousand).
        /// platform.claude.com/docs/en/about-claude/pricing, checked 07/12/2026.
        static let haiku = Rates(inputPerMillion: 0.10, outputPerMillion: 0.50)
        /// A reply served by another model (a safety fallback). Priced at the older Opus rate
        /// so the estimate errs on the high side.
        static let unknownModel = Rates(inputPerMillion: 5, outputPerMillion: 25)

        static func forModel(_ model: String?) -> Rates {
            switch model {
            case ClaudeConfig.model: .sonnet
            case ClaudeConfig.lightModel: .haiku
            default: .unknownModel
            }
        }
    }

    struct Usage: Codable, Hashable, Sendable {
        let inputTokens: Int
        let outputTokens: Int
        let cacheCreationInputTokens: Int?
        let cacheReadInputTokens: Int?

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
            case cacheCreationInputTokens = "cache_creation_input_tokens"
            case cacheReadInputTokens = "cache_read_input_tokens"
        }
    }

    /// Cost of one call in millionths of a dollar, rounded up. Cache writes count 1.25× input,
    /// reads 0.1× (Larder doesn't cache, but they're counted if present).
    static func costMicros(_ usage: Usage, servedBy model: String?) -> Int {
        let rates = Rates.forModel(model)
        let input = Double(usage.inputTokens)
            + Double(usage.cacheCreationInputTokens ?? 0) * 1.25
            + Double(usage.cacheReadInputTokens ?? 0) * 0.1
        let dollars = (input * rates.inputPerMillion + Double(usage.outputTokens) * rates.outputPerMillion) / 1_000_000
        return Int((dollars * 1_000_000).rounded(.up))
    }

    /// Reads `usage` and `model` from a Messages API response body. Nil if there's no usage.
    static func cost(fromResponse data: Data) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usageObject = object["usage"],
              let usageData = try? JSONSerialization.data(withJSONObject: usageObject),
              let usage = try? JSONDecoder().decode(Usage.self, from: usageData)
        else { return nil }
        return costMicros(usage, servedBy: object["model"] as? String)
    }

    static func startOfMonth(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// Records in the calendar month containing `now`. A new month starts from zero.
    static func thisMonth(_ records: [Record], now: Date, calendar: Calendar = .current) -> [Record] {
        let start = startOfMonth(now, calendar: calendar)
        return records.filter { $0.at >= start && $0.at <= now }
    }

    /// Spend in the calendar month containing `now`, in dollars.
    static func monthToDate(_ records: [Record], now: Date, calendar: Calendar = .current) -> Double {
        dollars(thisMonth(records, now: now, calendar: calendar).reduce(0) { $0 + $1.costMicros })
    }

    /// This month's spend by kind, in dollars.
    static func byKind(_ records: [Record], now: Date, calendar: Calendar = .current) -> [Kind: Double] {
        thisMonth(records, now: now, calendar: calendar)
            .reduce(into: [:]) { $0[$1.kind, default: 0] += dollars($1.costMicros) }
    }

    enum Level: Equatable, Sendable { case ok, warning, reached }

    static func level(spent: Double, limit: Double) -> Level {
        if spent >= limit { return .reached }
        if spent >= limit * warningShare { return .warning }
        return .ok
    }

    static func format(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    private static func dollars(_ micros: Int) -> Double { Double(micros) / 1_000_000 }
}

/// Where the spend records and the limit live: UserDefaults on this phone.
/// Thread-safe, so the Claude client can use it from any task.
final class ClaudeSpendLedger: Sendable {
    static let shared = ClaudeSpendLedger()
    fileprivate static let recordsKey = "claudeSpendRecords"

    /// UserDefaults is documented as thread-safe; the lock keeps read-modify-write of the records whole.
    nonisolated(unsafe) private let defaults: UserDefaults
    private let lock = OSAllocatedUnfairLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var limit: Double {
        defaults.object(forKey: ClaudeSpend.limitKey) as? Double ?? ClaudeSpend.defaultLimit
    }

    func records() -> [ClaudeSpend.Record] {
        lock.withLock { load() }
    }

    func monthToDate(now: Date = .now) -> Double {
        ClaudeSpend.monthToDate(records(), now: now)
    }

    func level(now: Date = .now) -> ClaudeSpend.Level {
        ClaudeSpend.level(spent: monthToDate(now: now), limit: limit)
    }

    /// Adds one call's cost. Drops anything older than last month, so the list stays short.
    func add(_ kind: ClaudeSpend.Kind, costMicros: Int, at date: Date = .now) {
        lock.withLock {
            let keepFrom = Calendar.current.date(byAdding: .month, value: -1,
                                                 to: ClaudeSpend.startOfMonth(date)) ?? date
            var all = load().filter { $0.at >= keepFrom }
            all.append(.init(kind: kind, costMicros: costMicros, at: date))
            if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.recordsKey) }
        }
    }

    /// Saved results were shown instead of a call.
    func addReused(_ kind: ClaudeSpend.Kind, at date: Date = .now) {
        lock.withLock {
            var all = load()
            all.append(.init(kind: kind, costMicros: 0, at: date, reused: true))
            if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: Self.recordsKey) }
        }
    }

    private func load() -> [ClaudeSpend.Record] {
        guard let data = defaults.data(forKey: Self.recordsKey) else { return [] }
        return (try? JSONDecoder().decode([ClaudeSpend.Record].self, from: data)) ?? []
    }
}

extension ClaudeSpendLedger {
    /// DEBUG only: `-LarderSpendFixture` sets this month's spend to $4.20 of the limit,
    /// so the 80% warning can be checked in the simulator.
    static func seedIfAsked() {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-LarderSpendFixture") else { return }
        UserDefaults.standard.removeObject(forKey: recordsKey)
        shared.add(.fridgeScan, costMicros: 2_100_000)
        shared.add(.mealIdeas, costMicros: 1_500_000)
        shared.add(.foodPhoto, costMicros: 600_000)
        #endif
    }
}

