import Foundation
import UIKit

/// Turns a photo into a list of items for the confirm screen.
protocol FridgeScanService: Sendable {
    func scan(jpeg: Data, location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult
    /// Frames from one video, read together so something seen in several frames counts once.
    func scan(frames: [Data], location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult
}

extension FridgeScanService {
    /// Services that only read single photos read the first frame.
    func scan(frames: [Data], location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult {
        guard let first = frames.first else { throw .unreadable }
        return try await scan(jpeg: first, location: location)
    }
}

enum FridgeScanError: Error, Equatable {
    case claude(ClaudeError)
    case unreadable

    var message: String {
        switch self {
        case .claude(.refused): "Claude couldn't help with this photo. Try another one."
        case .claude(.truncated): "The photo had too much in it to finish. Try a closer photo of one shelf."
        case .claude(let error): error.message
        case .unreadable: ClaudeError.unreadableReply.message
        }
    }
}

/// Real scans: Claude vision with the prompt and schema in Services/Prompts.
struct ClaudeFridgeScanService: FridgeScanService {
    var client = ClaudeClient()
    /// A scan of the spice rack (Tommy, 12/12): every jar, bottle and packet, read label by label.
    var rack = false

    func scan(jpeg: Data, location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult {
        try await read([jpeg], text: "This photo is of my \(place(location)). \(ask)")
    }

    func scan(frames: [Data], location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult {
        try await read(frames, text: "These \(frames.count) photos are frames, in order, from one video panning across my \(place(location)). The same item often shows in several frames: list each item once, but list every different item, even one that shows in only one frame. \(ask)", effort: "high")
    }

    private func place(_ location: StorageLocation) -> String {
        rack ? "spice rack (herbs, spices, oils, sauces and other staples)" : location.title.lowercased()
    }

    private var ask: String {
        rack ? "This is a spice rack scan: follow the spice rack rules. List every jar, bottle and packet you can see."
             : "List the food you can see."
    }

    /// Video frames use high effort (Tommy, 22/12): matching items across many frames is the hard part.
    private func read(_ images: [Data], text: String, effort: String = "medium") async throws(FridgeScanError) -> ScanParseResult {
        guard let prompt = Prompts.text("fridge-scan"), let schema = Prompts.data("fridge-scan.schema", ext: "json") else {
            throw .claude(.badResponse)
        }
        let reply: String
        do {
            reply = try await client.jsonReply(.fridgeScan, system: prompt, imagesJPEG: images, text: text, schemaJSON: schema,
                                             effort: effort)
        } catch {
            throw .claude(error)
        }
        do {
            return try ScanResultParser.parse(reply)
        } catch {
            throw .unreadable
        }
    }
}

/// Canned reply for previews, and for the simulator with the `-LarderScanFixture` launch argument,
/// so the confirm screen can be checked without an API key.
struct FixtureFridgeScanService: FridgeScanService {
    static let reply = """
    {"items":[
      {"name":"Chicken thighs","quantity":6,"unit":"count","confidence":"high","use_by_days":1,"note":null},
      {"name":"Leeks","quantity":2,"unit":"count","confidence":"high","use_by_days":5,"note":null},
      {"name":"Cheddar","quantity":200,"unit":"g","confidence":"high","use_by_days":21,"note":null},
      {"name":"Eggs","quantity":8,"unit":"count","confidence":"high","use_by_days":14,"note":null},
      {"name":"Spinach","quantity":1,"unit":"pack","confidence":"high","use_by_days":3,"note":null},
      {"name":"Double cream","quantity":300,"unit":"ml","confidence":"high","use_by_days":4,"note":null},
      {"name":"Butter","quantity":1,"unit":"pack","confidence":"high","use_by_days":30,"note":null},
      {"name":"Mushrooms","quantity":250,"unit":"g","confidence":"high","use_by_days":4,"note":null},
      {"name":"Unknown tub","quantity":1,"unit":"count","confidence":"low","use_by_days":null,"note":"Top right, no label visible"}
    ]}
    """

    var delay: Duration = .seconds(1)

    func scan(jpeg: Data, location: StorageLocation) async throws(FridgeScanError) -> ScanParseResult {
        try? await Task.sleep(for: delay)
        do { return try ScanResultParser.parse(Self.reply) } catch { throw .unreadable }
    }
}

/// Canned Claude replies in DEBUG builds, so screens can be checked in the simulator
/// without an API key. `-LarderFixtures` turns on all of them; `-LarderScanFixture` still works for scans.
enum ClaudeFixtures {
    static func enabled(_ flag: String) -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-LarderFixtures") || arguments.contains(flag)
        #else
        return false
        #endif
    }
}

enum Prompts {
    static func text(_ name: String) -> String? {
        data(name, ext: "txt").flatMap { String(data: $0, encoding: .utf8) }
    }

    static func data(_ name: String, ext: String) -> Data? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? Data(contentsOf: $0) }
    }
}

enum ScanImage {
    /// Long edge in pixels. Enough to read labels; keeps uploads small and quick.
    static let maxLongEdge: CGFloat = 1600
    /// A video sends several frames, so each is smaller to keep the request quick and cheap.
    static let frameLongEdge: CGFloat = 1280

    /// Downscales (and bakes in orientation) then encodes as JPEG.
    static func jpeg(from image: UIImage, maxLongEdge: CGFloat = ScanImage.maxLongEdge, quality: CGFloat = 0.8) -> Data? {
        let size = image.size
        let scale = min(1, maxLongEdge / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}
