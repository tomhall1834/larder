import AVFoundation
import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// Stills from a video of a fridge or cupboard (Tommy, 09/12). Claude reads photos, not video, so
/// a few frames spread through the clip go to it together.
enum VideoFrames {
    /// Enough to see each shelf of a slow pan without making the request slow or costly.
    static let maxFrames = 8
    /// Longer than this and only the first minute is read.
    static let maxSeconds = 60.0

    static func extract(from url: URL, count: Int = maxFrames) async -> [UIImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let seconds = min(duration.seconds, maxSeconds)
        guard seconds.isFinite, seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: ScanImage.frameLongEdge, height: ScanImage.frameLongEdge)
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
        let frames = max(1, min(count, Int(seconds.rounded(.up))))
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
