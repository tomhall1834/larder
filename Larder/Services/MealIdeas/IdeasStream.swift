import Foundation

/// Finds the meals that are already complete in a reply that is still streaming in (LARD-69),
/// so each idea can be shown as soon as Claude has finished writing it.
/// The reply is `{"ideas":[{…},{…},…]}`; this returns the text of every finished `{…}` in the array.
enum IdeasStream {
    static func completeIdeaObjects(in text: String) -> [Substring] {
        guard let key = text.range(of: "\"ideas\""),
              let open = text[key.upperBound...].firstIndex(of: "[") else { return [] }
        var objects: [Substring] = []
        var depth = 0
        var inString = false
        var escaped = false
        var start: String.Index?
        var index = text.index(after: open)
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
            } else {
                switch character {
                case "\"": inString = true
                case "{", "[":
                    if depth == 0, character == "{" { start = index }
                    depth += 1
                case "}", "]":
                    if depth == 0 { return objects } // end of the ideas array
                    depth -= 1
                    if depth == 0, character == "}", let begin = start {
                        objects.append(text[begin...index])
                        start = nil
                    }
                default: break
                }
            }
            index = text.index(after: index)
        }
        return objects
    }
}

/// Turns finished meal objects into recipes, once each, as the reply grows.
struct IdeasStreamReader {
    let pantryIDs: [String: UUID]
    let servings: Int
    private(set) var ideas: [Recipe] = []
    private(set) var skipped = 0
    private var seen = 0

    init(pantryIDs: [String: UUID], servings: Int) {
        self.pantryIDs = pantryIDs
        self.servings = servings
    }

    /// Reads the reply so far; returns the recipes that are new since last time.
    mutating func read(_ text: String) -> [Recipe] {
        let objects = IdeasStream.completeIdeaObjects(in: text)
        guard objects.count > seen else { return [] }
        var fresh: [Recipe] = []
        for object in objects[seen...] {
            if let result = try? IdeasParser.parse("{\"ideas\":[\(object)]}", pantryIDs: pantryIDs, servings: servings) {
                fresh += result.ideas
                skipped += result.skipped
            } else {
                skipped += 1
            }
        }
        seen = objects.count
        let room = max(0, IdeasParser.maxIdeas - ideas.count)
        fresh = Array(fresh.prefix(room))
        ideas += fresh
        return fresh
    }
}
