import Foundation

/// A time mentioned in a recipe step (LARD-82). A range counts down the lower figure.
struct StepDuration: Equatable, Sendable {
    var seconds: Int
    /// The top of a range ("25-30 min").
    var upperSeconds: Int?

    /// "10 min", "25–30 min", "1 hr 30 min", "45 sec".
    var label: String {
        guard let upperSeconds else { return Self.text(seconds) }
        if seconds % 60 == 0, upperSeconds % 60 == 0, upperSeconds < 3600 {
            return "\(seconds / 60)–\(upperSeconds / 60) min"
        }
        return "\(Self.text(seconds))–\(Self.text(upperSeconds))"
    }

    static func text(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) hr") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if rest > 0 || parts.isEmpty { parts.append("\(rest) sec") }
        return parts.joined(separator: " ")
    }
}

/// Finds durations in a step: "simmer for 10 minutes", "bake 25-30 min", "1 1/2 hours",
/// "1 hour 30 minutes", "half an hour". Pure, so it's tested.
enum StepDurations {
    private static let number = #"(?:\d+\s+\d/\d|\d+\s*[½¼¾]|\d/\d|[½¼¾]|\d+(?:\.\d+)?)"#
    private static let unit = #"(?:hours?|hrs?|minutes?|mins?|seconds?|secs?)\b"#

    private static var pattern: String {
        let words = #"(?:an? hour and a half|half an hour|a quarter of an hour|an hour|a minute)\b"#
        let range = "(?<low>\(number))(?:\\s*(?:-|–|—|to|or)\\s*(?<high>\(number)))?\\s*-?\\s*(?<unit>\(unit))"
        let extra = "(?:\\s*(?:and\\s+)?(?<more>\(number))\\s*(?<moreunit>(?:minutes?|mins?)\\b))?"
        let half = "(?<andhalf>\\s+and a half\\b)?"
        return "(?<![\\w/.])(?:(?<words>\(words))|\(range)\(half)\(extra))"
    }

    static func find(in step: String) -> [StepDuration] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let text = step as NSString
        return regex.matches(in: step, range: NSRange(location: 0, length: text.length)).compactMap { match in
            func group(_ name: String) -> String? {
                let range = match.range(withName: name)
                return range.location == NSNotFound ? nil : text.substring(with: range).lowercased()
            }
            if let words = group("words") {
                let seconds = switch words {
                case "half an hour": 1800
                case "a quarter of an hour": 900
                case "an hour": 3600
                case "a minute": 60
                default: 5400
                }
                return StepDuration(seconds: seconds)
            }
            guard let unitName = group("unit"), let low = group("low").flatMap(value) else { return nil }
            let scale: Double = unitName.hasPrefix("h") ? 3600 : unitName.hasPrefix("m") ? 60 : 1
            var extra = 0.0
            if group("andhalf") != nil { extra += scale / 2 }
            if scale == 3600, let more = group("more").flatMap(value) { extra += more * 60 }
            let seconds = Int((low * scale + extra).rounded())
            let upper = group("high").flatMap(value).map { Int(($0 * scale + extra).rounded()) }
            // Under 5 seconds or over a day isn't something to time.
            guard (5...86_400).contains(seconds) else { return nil }
            return StepDuration(seconds: seconds, upperSeconds: upper.flatMap { $0 > seconds ? $0 : nil })
        }
    }

    private static func value(_ text: String) -> Double? {
        let fractions: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75]
        if let last = text.last, let fraction = fractions[last] {
            return (Double(text.dropLast().trimmingCharacters(in: .whitespaces)) ?? 0) + fraction
        }
        return text.split(whereSeparator: \.isWhitespace).reduce(Optional(0.0)) { total, part in
            guard let total else { return nil }
            let pieces = part.split(separator: "/")
            if pieces.count == 2, let top = Double(pieces[0]), let bottom = Double(pieces[1]), bottom > 0 {
                return total + top / bottom
            }
            return Double(part).map { total + $0 }
        }
    }
}
