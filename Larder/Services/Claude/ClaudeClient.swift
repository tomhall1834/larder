import Foundation
import os

/// The one place that knows which Claude models Larder uses.
enum ClaudeConfig {
    /// Sonnet 5.5: full recipes, week plans, photos and exercise sessions.
    static let model = "claude-sonnet-5-5"
    /// Haiku 5.5 (LARD-121): short, light answers (food lookups and meal idea outlines),
    /// about a twentieth of Sonnet's price. Model ID from platform.claude.com/docs/en/models/haiku-5-5/overview.
    static let lightModel = "claude-haiku-5-5"

    static func model(for kind: ClaudeSpend.Kind) -> String {
        switch kind {
        case .foodLookup, .mealIdeas, .recipeAsk, .recipeImport: lightModel
        case .fridgeScan, .recipeDetail, .foodPhoto, .weekPlan, .training: model
        }
    }
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let apiVersion = "2026-10-21"
    /// Server-side refusal fallback: if a classifier declines, the API retries
    /// on the model Anthropic recommends for that category, inside the same call.
    static let fallbackBeta = "server-side-fallback-2026-07-01"
}

enum ClaudeError: Error, Equatable {
    case missingKey
    case invalidKey
    case rateLimited
    case overloaded
    case offline
    case refused
    case truncated
    case badResponse
    case unreadableReply
    case spendLimitReached

    /// Plain-English message for the scan screen.
    var message: String {
        switch self {
        case .missingKey: "Add your Claude API key in Settings first."
        case .invalidKey: "Claude didn't accept the API key. Check it in Settings."
        case .rateLimited: "Claude is busy right now. Wait a minute and try again."
        case .overloaded: "Claude is having trouble right now. Try again in a moment."
        case .offline: "Couldn't reach Claude. Check your connection and try again."
        case .refused: "Claude couldn't help with this one. Try again."
        case .truncated: "Claude's reply was too long to finish. Try again."
        case .badResponse: "Something went wrong talking to Claude. Try again."
        case .unreadableReply: "Claude's reply couldn't be read, so nothing was added. Try again, or add items by hand."
        case .spendLimitReached: "You've reached this month's Claude spending limit. Raise it in Settings, or wait until the 1st."
        }
    }
}

/// Minimal Messages API client over URLSession (no third-party SDK, per CLAUDE.md).
/// The API key comes from Keychain on each call and is never logged.
struct ClaudeClient: Sendable {
    var apiKey = ClaudeAPIKey()
    var session: URLSession = .shared
    /// The monthly spend limit (LARD-68): checked before each call, and each call's cost added after.
    var spend: ClaudeSpendLedger = .shared

    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "Claude")

    /// Sends one image with instructions and returns the text of Claude's JSON reply,
    /// constrained to `schema` with structured outputs.
    func jsonReply(_ kind: ClaudeSpend.Kind, system: String, imageJPEG: Data, text: String, schemaJSON: Data,
                   effort: String = "medium", maxTokens: Int = 16_000) async throws(ClaudeError) -> String {
        let request = try buildRequest(Options(model: ClaudeConfig.model(for: kind), system: system, images: [imageJPEG], text: text, schemaJSON: schemaJSON,
                                               effort: effort, maxTokens: maxTokens))
        return try await send(kind, request)
    }

    /// Text-only version.
    /// Several photos in one request (Tommy, 09/12): the frames of a video, read together so
    /// the same thing in two frames is counted once.
    func jsonReply(_ kind: ClaudeSpend.Kind, system: String, imagesJPEG: [Data], text: String, schemaJSON: Data,
                   effort: String = "medium", maxTokens: Int = 16_000) async throws(ClaudeError) -> String {
        let request = try buildRequest(Options(model: ClaudeConfig.model(for: kind), system: system, images: imagesJPEG, text: text, schemaJSON: schemaJSON,
                                               effort: effort, maxTokens: maxTokens))
        return try await send(kind, request)
    }

    func jsonReply(_ kind: ClaudeSpend.Kind, system: String, text: String, schemaJSON: Data,
                   effort: String = "medium", maxTokens: Int = 16_000) async throws(ClaudeError) -> String {
        let request = try buildRequest(Options(model: ClaudeConfig.model(for: kind), system: system, images: [], text: text, schemaJSON: schemaJSON,
                                               effort: effort, maxTokens: maxTokens))
        return try await send(kind, request)
    }

    /// Streams a text-only JSON reply (LARD-69, meal ideas). `onText` gets the reply so far each
    /// time more arrives, so the caller can show results before the reply is finished.
    /// No thinking (the answer starts straight away), and the system prompt is marked for
    /// prompt caching so repeat requests skip re-reading it.
    func streamJSONReply(_ kind: ClaudeSpend.Kind, system: String, text: String, schemaJSON: Data,
                         effort: String, maxTokens: Int = 16_000,
                         onText: @Sendable (String) async -> Void) async throws(ClaudeError) -> StreamResult {
        let request = try buildRequest(Options(model: ClaudeConfig.model(for: kind), system: system, images: [], text: text, schemaJSON: schemaJSON,
                                               effort: effort, maxTokens: maxTokens,
                                               stream: true, thinkingOff: true, cacheSystem: true))
        let started = ContinuousClock.now
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            Self.log.error("Claude stream failed: \((error as? URLError)?.code.rawValue ?? -1, privacy: .public)")
            throw .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            do { for try await byte in bytes { body.append(byte) } } catch {}
            if let cost = ClaudeSpend.cost(fromResponse: body) { spend.add(kind, costMicros: cost) }
            throw Self.error(forStatus: status)
        }

        var events = SSEAccumulator()
        do {
            for try await line in bytes.lines {
                let before = events.text.count
                events.consume(line: line)
                if events.firstTextAt == nil, events.text.count > before { events.firstTextAt = ContinuousClock.now }
                if events.text.count > before { await onText(events.text) }
            }
        } catch {
            if let cost = events.costMicros { spend.add(kind, costMicros: cost) }
            throw .offline
        }
        if let cost = events.costMicros { spend.add(kind, costMicros: cost) }

        switch events.stopReason {
        case "refusal": throw .refused
        case "max_tokens": throw .truncated
        default: break
        }
        if events.errored { throw .overloaded }
        guard !events.text.isEmpty else { throw .unreadableReply }
        return StreamResult(text: events.text, usage: events.usage,
                            firstText: events.firstTextAt.map { $0 - started }, total: ContinuousClock.now - started)
    }

    struct StreamResult: Sendable {
        let text: String
        let usage: ClaudeSpend.Usage?
        /// From sending the request to the first reply text, and to the end.
        let firstText: Duration?
        let total: Duration
    }

    private struct Options {
        var model: String
        var system: String
        var images: [Data]
        var text: String
        var schemaJSON: Data
        var effort: String
        var maxTokens: Int
        var stream = false
        var thinkingOff = false
        var cacheSystem = false
    }

    private func buildRequest(_ options: Options) throws(ClaudeError) -> URLRequest {
        guard spend.level() != .reached else { throw .spendLimitReached }
        let key: String
        do {
            guard let stored = try apiKey.load(), !stored.isEmpty else { throw ClaudeError.missingKey }
            key = stored
        } catch {
            throw .missingKey
        }

        guard let schema = try? JSONSerialization.jsonObject(with: options.schemaJSON) else { throw .badResponse }
        var content: [[String: Any]] = []
        for image in options.images {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                        "data": image.base64EncodedString()]])
        }
        content.append(["type": "text", "text": options.text])
        var body: [String: Any] = [
            "model": options.model,
            "max_tokens": options.maxTokens,
            "system": options.cacheSystem
                ? [["type": "text", "text": options.system, "cache_control": ["type": "ephemeral"]]] as Any
                : options.system,
            "output_config": [
                "effort": options.effort,
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [[
                "role": "user",
                "content": content,
            ]],
        ]
        // Haiku 5.5 has no server-side fallback (a refusal stays a refusal), so only Sonnet asks for one.
        let fallback = Self.usesServerFallback(options.model)
        if fallback { body["fallbacks"] = "default" }
        if options.stream { body["stream"] = true }
        if options.thinkingOff { body["thinking"] = Self.thinkingOff(for: options.model) }

        // Many images (a video's frames) take longer to upload and read.
        var request = URLRequest(url: ClaudeConfig.endpoint, timeoutInterval: options.images.count > 4 ? 240 : 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(ClaudeConfig.apiVersion, forHTTPHeaderField: "anthropic-version")
        if fallback { request.setValue(ClaudeConfig.fallbackBeta, forHTTPHeaderField: "anthropic-beta") }
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw .badResponse
        }
        return request
    }

    /// Both models think by default. Sonnet 5.5 turns it off with "between_tools" ("disabled" is a 400);
    /// Haiku 5.5 is the other way round ("disabled" works at high effort or below, "between_tools" is a 400).
    /// From platform.claude.com/docs/en/build-with-claude/thinking.
    static func thinkingOff(for model: String) -> [String: String] {
        model == ClaudeConfig.lightModel ? ["type": "disabled"] : ["type": "between_tools"]
    }

    /// platform.claude.com/docs/en/build-with-claude/refusals-and-fallback: "Claude Haiku 5.5 has no server-side fallback".
    static func usesServerFallback(_ model: String) -> Bool { model != ClaudeConfig.lightModel }

    private func send(_ kind: ClaudeSpend.Kind, _ request: URLRequest) async throws(ClaudeError) -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.log.error("Claude request failed: \((error as? URLError)?.code.rawValue ?? -1, privacy: .public)")
            throw .offline
        }

        // Billed whenever the API reports usage, even if the reply is then refused or unreadable.
        if let cost = ClaudeSpend.cost(fromResponse: data) { spend.add(kind, costMicros: cost) }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Self.error(forStatus: status) }
        return try Self.replyText(from: data)
    }

    private static func error(forStatus status: Int) -> ClaudeError {
        switch status {
        case 401, 403: return .invalidKey
        case 429: return .rateLimited
        case 500...599: return .overloaded
        default:
            log.error("Claude returned HTTP \(status, privacy: .public)")
            return .badResponse
        }
    }

    /// Pulls the text out of a Messages API response, checking stop_reason first.
    static func replyText(from data: Data) throws(ClaudeError) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = object["content"] as? [[String: Any]]
        else { throw .badResponse }

        switch object["stop_reason"] as? String {
        case "refusal": throw .refused
        case "max_tokens": throw .truncated
        default: break
        }

        let text = content
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else { throw .unreadableReply }
        return text
    }
}

/// Reads a Messages API event stream line by line: the reply text, the stop reason, and usage
/// (input from `message_start`, output from the last `message_delta`). Pure, so it's tested.
struct SSEAccumulator: Sendable {
    private(set) var text = ""
    private(set) var stopReason: String?
    private(set) var model: String?
    private(set) var errored = false
    private var input: (tokens: Int, cacheWrite: Int?, cacheRead: Int?)?
    private var outputTokens = 0
    var firstTextAt: ContinuousClock.Instant?

    mutating func consume(line: String) {
        guard line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard let data = payload.data(using: .utf8),
              let event = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        switch event["type"] as? String {
        case "message_start":
            let message = event["message"] as? [String: Any]
            model = message?["model"] as? String
            if let usage = message?["usage"] as? [String: Any] {
                input = (usage["input_tokens"] as? Int ?? 0,
                         usage["cache_creation_input_tokens"] as? Int,
                         usage["cache_read_input_tokens"] as? Int)
                outputTokens = usage["output_tokens"] as? Int ?? 0
            }
        case "content_block_delta":
            let delta = event["delta"] as? [String: Any]
            if delta?["type"] as? String == "text_delta", let piece = delta?["text"] as? String { text += piece }
        case "message_delta":
            if let reason = (event["delta"] as? [String: Any])?["stop_reason"] as? String { stopReason = reason }
            if let output = (event["usage"] as? [String: Any])?["output_tokens"] as? Int { outputTokens = output }
        case "error":
            errored = true
        default:
            break
        }
    }

    var usage: ClaudeSpend.Usage? {
        guard let input else { return nil }
        return ClaudeSpend.Usage(inputTokens: input.tokens, outputTokens: outputTokens,
                                 cacheCreationInputTokens: input.cacheWrite, cacheReadInputTokens: input.cacheRead)
    }

    var costMicros: Int? { usage.map { ClaudeSpend.costMicros($0, servedBy: model) } }
}

