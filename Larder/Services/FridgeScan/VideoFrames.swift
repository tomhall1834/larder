import AVFoundation
import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// Stills from a video of a fridge or cupboard (Tommy, 09/12). Claude reads photos, not video, so
/// frames spread through the clip go to it together.
///
/// Tommy, 22/12: video scans still missed things. Three fixes:
/// - Each frame is decoded at the time asked for. Before, the generator was allowed to return the
///   nearest keyframe, so several frames could be the same (often blurred) picture.
/// - Around each time, a few nearby frames are decoded and the sharpest is kept.
/// - One frame a second, up to 30, and near-duplicates (the phone held still) are dropped.
enum VideoFrames {
    /// Claude takes up to 100 images in a request; 30 keeps the upload and the reply reasonably quick.
    static let maxFrames = 30
    static let secondsPerFrame = 1.0
    /// Longer than this and only the first minute is read.
    static let maxSeconds = 60.0
    /// Candidate frames around each time, this far apart; the sharpest one is kept.
    static let candidateOffsets: [Double] = [-0.2, 0, 0.2]
    /// Side of the small greyscale copy used for the sharpness and duplicate checks.
    static let probeSide = 160
    /// Mean difference (0 to 255) below which two frames count as the same view.
    static let duplicateThreshold = 6.0

    static func extract(from url: URL, count: Int = maxFrames, longEdge: CGFloat = ScanImage.frameLongEdge) async -> [UIImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let seconds = min(duration.seconds, maxSeconds)
        guard seconds.isFinite, seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longEdge, height: longEdge)
        let tolerance = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var picked: [(image: CGImage, probe: [UInt8])] = []
        for time in times(seconds: seconds, count: count) {
            var best: (image: CGImage, probe: [UInt8], sharpness: Double)?
            for offset in candidateOffsets {
                let at = min(max(0, time + offset), seconds)
                guard let (image, _) = try? await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)),
                      let probe = greyscale(image, side: probeSide) else { continue }
                let score = sharpness(probe, side: probeSide)
                if score > (best?.sharpness ?? -1) { best = (image, probe, score) }
            }
            guard let best else { continue }
            if let last = picked.last, meanDifference(last.probe, best.probe) < duplicateThreshold { continue }
            picked.append((best.image, best.probe))
        }
        return picked.map { UIImage(cgImage: $0.image) }
    }

    /// Evenly spread, away from the very start and end where the phone is still moving into place.
    static func times(seconds: Double, count: Int) -> [Double] {
        let frames = max(1, min(count, Int((seconds / secondsPerFrame).rounded(.up))))
        return (0..<frames).map { seconds * (Double($0) + 0.5) / Double(frames) }
    }

    /// Variance of the Laplacian: high for crisp edges, low for motion blur.
    static func sharpness(_ pixels: [UInt8], side: Int) -> Double {
        guard side > 2, pixels.count == side * side else { return 0 }
        var sum = 0.0, sumSquares = 0.0, n = 0.0
        for y in 1..<(side - 1) {
            for x in 1..<(side - 1) {
                let i = y * side + x
                let value = 4 * Double(pixels[i]) - Double(pixels[i - 1]) - Double(pixels[i + 1])
                    - Double(pixels[i - side]) - Double(pixels[i + side])
                sum += value
                sumSquares += value * value
                n += 1
            }
        }
        let mean = sum / n
        return sumSquares / n - mean * mean
    }

    /// Mean absolute difference between two same-sized greyscale probes, 0 to 255.
    static func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var total = 0
        for i in a.indices { total += abs(Int(a[i]) - Int(b[i])) }
        return Double(total) / Double(a.count)
    }

    /// A small square greyscale copy (aspect ignored; only used for comparisons).
    static func greyscale(_ image: CGImage, side: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}

/// A video chosen in Photos, copied somewhere the app can read it.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
