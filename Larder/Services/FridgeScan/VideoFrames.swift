import AVFoundation
import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// Stills from a video of a fridge or cupboard (Tommy, 09/12). Claude reads photos, not video, so
/// a few frames spread through the clip go to it together.
enum VideoFrames {
    /// About one frame every 1.5 seconds, up to this many (Tommy, 12/12: 8 frames missed a lot of
    /// a spice rack). Claude takes up to 100 images in a request; 16 keeps it quick and cheap.
    static let maxFrames = 16
    static let secondsPerFrame = 1.5
    /// Longer than this and only the first minute is read.
    static let maxSeconds = 60.0

    static func extract(from url: URL, count: Int = maxFrames, longEdge: CGFloat = ScanImage.frameLongEdge) async -> [UIImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let seconds = min(duration.seconds, maxSeconds)
        guard seconds.isFinite, seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longEdge, height: longEdge)
        var frames: [UIImage] = []
        for time in times(seconds: seconds, count: count) {
            if let (image, _) = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)) {
                frames.append(UIImage(cgImage: image))
            }
        }
        return frames
    }

    /// Evenly spread, away from the very start and end where the phone is still moving into place.
    static func times(seconds: Double, count: Int) -> [Double] {
        let frames = max(1, min(count, Int((seconds / secondsPerFrame).rounded(.up))))
        return (0..<frames).map { seconds * (Double($0) + 0.5) / Double(frames) }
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
