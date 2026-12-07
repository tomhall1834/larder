import Foundation
import Testing
@testable import Larder

/// LARD-113: a Health workout's breakdown.
@Suite struct WorkoutBreakdownTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func maximumHeartRateUsesTanaka() {
        #expect(WorkoutBreakdown.maxHeartRate(age: 35) == 184)
        #expect(WorkoutBreakdown.maxHeartRate(age: nil) == nil)
        #expect(WorkoutBreakdown.maxHeartRate(age: 5) == nil)
    }

    @Test func heartRateIsAveragedByMinute() {
        let samples: [(Date, Double)] = [(start.addingTimeInterval(5), 100), (start.addingTimeInterval(50), 110),
                                         (start.addingTimeInterval(65), 130), (start.addingTimeInterval(200), 0)]
        let points = WorkoutBreakdown.perMinute(samples, start: start)
        #expect(points == [.init(minute: 0, bpm: 105), .init(minute: 1, bpm: 130)])
    }

    @Test func minutesFallIntoZones() {
        let heart = [90, 100, 120, 140, 150, 160, 170, 185].enumerated().map { WorkoutDetail.HeartPoint(minute: $0.offset, bpm: $0.element) }
        let zones = WorkoutBreakdown.zones(heart, max: 184)
        // 90 is under 50% so counts as zone 1; 100 and 120 are zone 1 (55%) and 2 (65%).
        #expect(zones.map(\.minutes) == [2, 1, 1, 2, 2])
        #expect(zones[0].lowerBPM == 92 && zones[0].upperBPM == 109)
        #expect(zones[4].upperBPM == nil)
        #expect(WorkoutBreakdown.zones(heart, max: nil).isEmpty)
    }

    @Test func paceForRunsAndSpeedForRides() {
        #expect(WorkoutBreakdown.pace(km: 5, minutes: 28, activity: .run) == "5:36 /km")
        #expect(WorkoutBreakdown.pace(km: 24, minutes: 60, activity: .cycle) == "24.0 km/h")
        #expect(WorkoutBreakdown.pace(km: 5, minutes: 30, activity: .strength) == nil)
        #expect(WorkoutBreakdown.pace(km: 0.05, minutes: 30, activity: .run) == nil)
    }

    @Test func statsShowOnlyWhatHealthHas() {
        let run = WorkoutRecord(start: start, minutes: 30, activity: .run, kcal: 300)
        #expect(WorkoutBreakdown.stats(run, detail: nil).map(\.title) == ["Time", "Active"])
        let detail = WorkoutDetail(start: start, end: start.addingTimeInterval(1_680), activeKcal: 310, restingKcal: 50,
                                   distanceKm: 5, averageBPM: 152, maxBPM: 171, elevationM: 40)
        let stats = WorkoutBreakdown.stats(run, detail: detail)
        #expect(stats.map(\.title) == ["Time", "Active", "Distance", "Average heart rate", "Climb"])
        #expect(stats[0].value == "28 min")
        #expect(stats[1].detail == "360 kcal in all")
        #expect(stats[2].detail == "5:36 /km")
        #expect(stats[3].detail == "Highest 171 bpm")
    }

    @Test func sourceLineSaysWhereItCameFrom() {
        let hiit = WorkoutRecord(start: start, minutes: 20, activity: .hiit, isFitnessPlus: true)
        let detail = WorkoutDetail(start: start, end: start, isIndoor: true, device: "Apple Watch")
        #expect(WorkoutBreakdown.sourceLine(hiit, detail: detail) == "Apple Watch · Indoor · Fitness+")
        #expect(WorkoutBreakdown.sourceLine(hiit, detail: nil) == "Apple Health · Fitness+")
    }
}
