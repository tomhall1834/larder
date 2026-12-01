import Foundation
import os

/// The one place that knows which Claude model Larder uses.
enum ClaudeConfig {
    static let model = "claude-sonnet-5-5"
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
        try await send(kind, system: system, image: imageJPEG, text: text, schemaJSON: schemaJSON,
                       effort: effort, maxTokens: maxTokens)
    }

    /// Text-only version, for meal ideas.
    func jsonReply(_ kind: ClaudeSpend.Kind, system: String, text: String, schemaJSON: Data,
                   effort: String = "medium", maxTokens: Int = 16_000) async throws(ClaudeError) -> String {
        try await send(kind, system: system, image: nil, text: text, schemaJSON: schemaJSON,
                       effort: effort, maxTokens: maxTokens)
    }

    private func send(_ kind: ClaudeSpend.Kind, system: String, image: Data?, text: String, schemaJSON: Data,
                      effort: String, maxTokens: Int) async throws(ClaudeError) -> String {
        guard spend.level() != .reached else { throw .spendLimitReached }
        let key: String
        do {
            guard let stored = try apiKey.load(), !stored.isEmpty else { throw ClaudeError.missingKey }
            key = stored
        } catch {
            throw .missingKey
        }

        guard let schema = try? JSONSerialization.jsonObject(with: schemaJSON) else { throw .badResponse }
        var content: [[String: Any]] = []
        if let image {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                        "data": image.base64EncodedString()]])
        }
        content.append(["type": "text", "text": text])
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": maxTokens,
            "system": system,
            "fallbacks": "default",
            "output_config": [
                "effort": effort,
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [[
                "role": "user",
                "content": content,
            ]],
        ]

        var request = URLRequest(url: ClaudeConfig.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue(ClaudeConfig.apiVersion, forHTTPHeaderField: "anthropic-version")
        request.setValue(ClaudeConfig.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } catch {
            throw .badResponse
        }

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
        switch status {
        case 200: break
        case 401, 403: throw .invalidKey
        case 429: throw .rateLimited
        case 500...599: throw .overloaded
        default:
            Self.log.error("Claude returned HTTP \(status, privacy: .public)")
            throw .badResponse
        }
        return try Self.replyText(from: data)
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
