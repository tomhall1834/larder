import Testing
@testable import Larder

/// Frame picking for video scans (Tommy, 22/12): sharpest frame wins, a still phone's repeats are dropped.
struct VideoFramesTests {
    let side = 16

    /// Black and white squares: lots of hard edges.
    func checkerboard() -> [UInt8] {
        (0..<(side * side)).map { i in ((i / side) / 2 + (i % side) / 2) % 2 == 0 ? 0 : 255 }
    }

    /// A smooth left-to-right ramp: what a blurred frame looks like.
    func ramp() -> [UInt8] {
        (0..<(side * side)).map { i in UInt8((i % side) * 255 / (side - 1)) }
    }

    @Test func aCrispFrameScoresHigherThanABlurredOne() {
        #expect(VideoFrames.sharpness(checkerboard(), side: side) > VideoFrames.sharpness(ramp(), side: side) * 10)
    }

    @Test func aFlatFrameHasNoSharpness() {
        #expect(VideoFrames.sharpness([UInt8](repeating: 128, count: side * side), side: side) == 0)
    }

    @Test func theSameViewCountsAsADuplicate() {
        var nudged = checkerboard()
        nudged[0] = 10
        #expect(VideoFrames.meanDifference(checkerboard(), nudged) < VideoFrames.duplicateThreshold)
        #expect(VideoFrames.meanDifference(checkerboard(), ramp()) > VideoFrames.duplicateThreshold)
    }

    @Test func mismatchedProbesAreNeverDuplicates() {
        #expect(VideoFrames.meanDifference([1, 2], [1]) == .infinity)
    }

    @Test func aMinuteGivesThirtyFramesAndLongerIsCapped() {
        #expect(VideoFrames.times(seconds: 60, count: VideoFrames.maxFrames).count == 30)
        #expect(VideoFrames.times(seconds: 20, count: VideoFrames.maxFrames).count == 20)
    }
}
