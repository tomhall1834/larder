import Foundation
import HealthKit
import Observation
import os

/// What Larder reads from Apple Health. Anything missing is nil, and the screens ask for it instead.
struct HealthSnapshot: Equatable, Sendable {
    struct Workout: Equatable, Sendable {
        var minutes: Int
        var name: String
    }

    /// Recent weigh-ins, newest first. Shown only as a 7-day average.
    var weights: [WeightSample] = []
    var heightCm: Double?
    var birth: DateComponents?
    var sex: BiologicalSex?
    /// Average daily active energy over the last 4 weeks (days with data only).
    var averageActiveKcal: Double?
    var todayActiveKcal: Double?
    var todayWorkout: Workout?
    /// Workouts in the last 8 weeks, for the training plan and Progress.
    var workouts: [WorkoutRecord] = []
    /// Active energy for each of the last 8 weeks' days.
    var dailyActive: [DayValue] = []
    /// Steps for each of the last 8 weeks' days.
    var dailySteps: [DayValue] = []

    var averageWeightKg: Double? { WeightTrend.currentAverage(weights) }
    var age: Int? { birth.flatMap { CalorieTarget.age(birth: $0) } }
    var isEmpty: Bool { self == HealthSnapshot() }
}

protocol HealthSource: Sendable {
    var isAvailable: Bool { get }
    /// True if the permission sheet still needs showing.
    func needsRequest() async -> Bool
    func requestAccess() async
    func snapshot() async -> HealthSnapshot
    /// Writes a logged food as dietary energy and macros. False if Health refused.
    func saveFood(id: String, name: String, nutrition: Nutrition, date: Date) async -> Bool
    func deleteFood(id: String) async
    /// Dietary water (LARD-109). False if Health refused.
    func saveWater(id: String, ml: Int, date: Date) async -> Bool
    func deleteWater(id: String) async
    /// One workout's breakdown (LARD-113). Nil if Health doesn't have it.
    func workoutDetail(id: UUID) async -> WorkoutDetail?
}

extension HealthSource {
    func saveWater(id: String, ml: Int, date: Date) async -> Bool { false }
    func deleteWater(id: String) async {}
    func workoutDetail(id: UUID) async -> WorkoutDetail? { nil }
}

/// Apple Health, asking only for the types CLAUDE.md lists.
/// HealthKit never says whether reading was allowed: a denied type just reads as empty,
/// so every read falls back to nil and the screens ask the person instead.
struct AppleHealth: HealthSource {
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "Health")
    private let store = HKHealthStore()

    static let readTypes: Set<HKObjectType> = [
        HKQuantityType(.bodyMass),
        HKQuantityType(.height),
        HKCharacteristicType(.dateOfBirth),
        HKCharacteristicType(.biologicalSex),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.basalEnergyBurned),
        HKQuantityType(.stepCount),
        HKObjectType.workoutType(),
        // A workout's breakdown (LARD-113, Tommy's request 07/12): heart rate and distance.
        HKQuantityType(.heartRate),
        HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.distanceCycling),
        HKQuantityType(.distanceSwimming),
    ]

    /// Food logging (slice 2b) writes these.
    static let writeTypes: Set<HKSampleType> = [
        HKQuantityType(.dietaryEnergyConsumed),
        HKQuantityType(.dietaryProtein),
        HKQuantityType(.dietaryCarbohydrates),
        HKQuantityType(.dietaryFatTotal),
        // Water logging (LARD-109, Tommy's ticket, 07/12).
        HKQuantityType(.dietaryWater),
    ]

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func needsRequest() async -> Bool {
        guard isAvailable else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: Self.writeTypes, read: Self.readTypes)
        return status != .unnecessary
    }

    func requestAccess() async {
        guard isAvailable else { return }
        do {
            try await store.requestAuthorization(toShare: Self.writeTypes, read: Self.readTypes)
        } catch {
            Self.log.error("Health permission request failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func snapshot() async -> HealthSnapshot {
        guard isAvailable else { return HealthSnapshot() }
        async let weights = weights()
        async let height = latest(.height, unit: .meterUnit(with: .centi))
        async let average = averageDailyActive(days: 28)
        async let today = todayActive()
        async let workout = todayWorkout()
        async let history = workouts(days: 63)
        async let daily = dailyTotals(.activeEnergyBurned, unit: .kilocalorie(), days: 63)
        async let steps = dailyTotals(.stepCount, unit: .count(), days: 63)
        return await HealthSnapshot(weights: weights, heightCm: height,
                                    birth: try? store.dateOfBirthComponents(),
                                    sex: sex(), averageActiveKcal: average,
                                    todayActiveKcal: today, todayWorkout: workout,
                                    workouts: history, dailyActive: daily, dailySteps: steps)
    }

    // MARK: Food

    func saveFood(id: String, name: String, nutrition: Nutrition, date: Date) async -> Bool {
        guard isAvailable,
              store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized else { return false }
        let metadata: [String: Any] = [
            HKMetadataKeyFoodType: name,
            HKMetadataKeySyncIdentifier: id,
            HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970),
        ]
        var samples: [HKQuantitySample] = [
            HKQuantitySample(type: HKQuantityType(.dietaryEnergyConsumed),
                             quantity: HKQuantity(unit: .kilocalorie(), doubleValue: nutrition.kcal),
                             start: date, end: date, metadata: metadata)
        ]
        let macros: [(HKQuantityTypeIdentifier, Double)] = [
            (.dietaryProtein, nutrition.protein), (.dietaryCarbohydrates, nutrition.carbs), (.dietaryFatTotal, nutrition.fat),
        ]
        for (type, grams) in macros where grams > 0 && store.authorizationStatus(for: HKQuantityType(type)) == .sharingAuthorized {
            var macroMetadata = metadata
            macroMetadata[HKMetadataKeySyncIdentifier] = "\(id)-\(type.rawValue)"
            samples.append(HKQuantitySample(type: HKQuantityType(type), quantity: HKQuantity(unit: .gram(), doubleValue: grams),
                                            start: date, end: date, metadata: macroMetadata))
        }
        do {
            try await store.save(samples)
            return true
        } catch {
            Self.log.error("Couldn't save food to Health: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func deleteFood(id: String) async {
        guard isAvailable else { return }
        let ids = [id] + [HKQuantityTypeIdentifier.dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal].map { "\(id)-\($0.rawValue)" }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ids)
        for type in Self.writeTypes {
            do {
                _ = try await store.deleteObjects(of: type, predicate: predicate)
            } catch {
                Self.log.error("Couldn't remove food from Health: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Water

    func saveWater(id: String, ml: Int, date: Date) async -> Bool {
        let type = HKQuantityType(.dietaryWater)
        guard isAvailable, store.authorizationStatus(for: type) == .sharingAuthorized else { return false }
        let metadata: [String: Any] = [HKMetadataKeySyncIdentifier: id,
                                       HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970)]
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: Double(ml)),
                                      start: date, end: date, metadata: metadata)
        do {
            try await store.save(sample)
            return true
        } catch {
            Self.log.error("Couldn't save water to Health: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func deleteWater(id: String) async {
        guard isAvailable else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id])
        do {
            _ = try await store.deleteObjects(of: HKQuantityType(.dietaryWater), predicate: predicate)
        } catch {
            Self.log.error("Couldn't remove water from Health: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Reads

    /// What the Watch recorded for one workout (LARD-113): energy, distance, heart rate minute by
    /// minute, climb, indoor or out, and the device. Anything Health won't share reads as nil.
    func workoutDetail(id: UUID) async -> WorkoutDetail? {
        guard isAvailable else { return nil }
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))],
                                            sortDescriptors: [], limit: 1)
        guard let workout = try? await query.result(for: store).first else { return nil }
        func sum(_ type: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Double? {
            workout.statistics(for: HKQuantityType(type))?.sumQuantity()?.doubleValue(for: unit)
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let heartStats = workout.statistics(for: HKQuantityType(.heartRate))
        let distance = [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
            .lazy.compactMap { sum($0, .meterUnit(with: .kilo)) }.first { $0 > 0 }
        let heartQuery = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate),
                                         predicate: HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate,
                                                                                options: .strictStartDate))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = (try? await heartQuery.result(for: store)) ?? []
        let heart = WorkoutBreakdown.perMinute(samples.map { ($0.startDate, $0.quantity.doubleValue(for: bpm)) },
                                               start: workout.startDate)
        let elevation = (workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        return WorkoutDetail(
            start: workout.startDate, end: workout.endDate,
            activeKcal: sum(.activeEnergyBurned, .kilocalorie()).map { Int($0.rounded()) },
            restingKcal: sum(.basalEnergyBurned, .kilocalorie()).map { Int($0.rounded()) },
            distanceKm: distance,
            averageBPM: (heartStats?.averageQuantity()?.doubleValue(for: bpm)).map { Int($0.rounded()) },
            maxBPM: (heartStats?.maximumQuantity()?.doubleValue(for: bpm)).map { Int($0.rounded()) },
            heart: heart,
            elevationM: elevation.map { Int($0.rounded()) },
            isIndoor: (workout.metadata?[HKMetadataKeyIndoorWorkout] as? NSNumber)?.boolValue,
            device: workout.device?.name ?? workout.sourceRevision.source.name)
    }

    /// The last 9 weeks of weigh-ins, enough for 8 weekly averages.
    private func weights() async -> [WeightSample] {
        let start = Calendar.current.date(byAdding: .day, value: -63, to: .now)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass),
                                                                         predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
                                            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 500)
        let samples = (try? await query.result(for: store)) ?? []
        return samples.map { WeightSample(date: $0.endDate, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id))],
                                            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        return (try? await query.result(for: store))?.first?.quantity.doubleValue(for: unit)
    }

    private func sex() -> BiologicalSex? {
        switch (try? store.biologicalSex())?.biologicalSex {
        case .female: .female
        case .male: .male
        case .other: .other
        default: nil
        }
    }

    private func averageDailyActive(days: Int) async -> Double? {
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: .now)
        guard let start = calendar.date(byAdding: .day, value: -days, to: end) else { return nil }
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned),
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum, anchorDate: end, intervalComponents: DateComponents(day: 1))
        guard let collection = try? await query.result(for: store) else { return nil }
        let totals = collection.statistics()
            .compactMap { $0.sumQuantity()?.doubleValue(for: .kilocalorie()) }
            .filter { $0 > 0 }
        // A week of data at least, so one day doesn't set the target.
        guard totals.count >= 7 else { return nil }
        return totals.reduce(0, +) / Double(totals.count)
    }

    /// Daily sums of a cumulative type (active energy, steps), oldest first.
    private func dailyTotals(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> [DayValue] {
        let calendar = Calendar.current
        let end = Date.now
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: end)) else { return [] }
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id),
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum, anchorDate: calendar.startOfDay(for: end), intervalComponents: DateComponents(day: 1))
        guard let collection = try? await query.result(for: store) else { return [] }
        return collection.statistics().compactMap { stats in
            stats.sumQuantity().map { DayValue(date: stats.startDate, value: $0.doubleValue(for: unit)) }
        }
    }

    private func workouts(days: Int) async -> [WorkoutRecord] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: .now)
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        let workouts = (try? await query.result(for: store)) ?? []
        return workouts.map { workout in
            let fitnessPlus = (workout.metadata?[HKMetadataKeyAppleFitnessPlusSession] as? NSNumber)?.boolValue ?? false
            let kcal = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?
                .doubleValue(for: .kilocalorie())
            return WorkoutRecord(start: workout.startDate, minutes: Int((workout.duration / 60).rounded()),
                                 activity: Self.activity(workout.workoutActivityType), isFitnessPlus: fitnessPlus,
                                 name: Self.name(workout.workoutActivityType), kcal: kcal.map { Int($0.rounded()) },
                                 healthID: workout.uuid)
        }
    }

    /// The name shown for a workout that wasn't planned (LARD-106). Nil uses the activity's own name.
    private static func name(_ type: HKWorkoutActivityType) -> String? {
        switch type {
        case .running: "Run"
        case .walking: "Walk"
        case .hiking: "Hike"
        case .cycling: "Cycle"
        case .swimming: "Swim"
        case .squash: "Squash"
        case .tennis: "Tennis"
        case .badminton: "Badminton"
        case .tableTennis: "Table tennis"
        case .soccer: "Football"
        case .rugby: "Rugby"
        case .golf: "Golf"
        case .rowing: "Rowing"
        case .elliptical: "Cross trainer"
        case .stairClimbing, .stairs: "Stairs"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .flexibility, .cooldown: "Stretching"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .coreTraining: "Core"
        case .crossTraining: "Cross training"
        case .highIntensityIntervalTraining: "HIIT"
        case .mixedCardio: "Cardio"
        case .boxing, .kickboxing: "Boxing"
        case .climbing: "Climbing"
        case .cardioDance, .socialDance: "Dance"
        case .paddleSports: "Paddling"
        case .skatingSports: "Skating"
        case .snowSports, .downhillSkiing, .crossCountrySkiing, .snowboarding: "Skiing"
        default: nil
        }
    }

    private static func activity(_ type: HKWorkoutActivityType) -> WorkoutActivity {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining: .strength
        case .highIntensityIntervalTraining, .mixedCardio, .kickboxing, .cardioDance: .hiit
        case .walking, .hiking: .walk
        case .running: .run
        case .cycling, .handCycling: .cycle
        default: .other
        }
    }

    private func todayActive() async -> Double? {
        let start = Calendar.current.startOfDay(for: .now)
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned),
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: nil)),
            options: .cumulativeSum)
        return (try? await query.result(for: store))??.sumQuantity()?.doubleValue(for: .kilocalorie())
    }

    private func todayWorkout() async -> HealthSnapshot.Workout? {
        let start = Calendar.current.startOfDay(for: .now)
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)])
        guard let workouts = try? await query.result(for: store), let first = workouts.first else { return nil }
        let minutes = Int((workouts.map(\.duration).reduce(0, +) / 60).rounded())
        return HealthSnapshot.Workout(minutes: minutes, name: Self.name(first.workoutActivityType))
    }

    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength training"
        case .running: "Run"
        case .walking: "Walk"
        case .cycling: "Ride"
        case .swimming: "Swim"
        case .yoga: "Yoga"
        case .highIntensityIntervalTraining: "HIIT"
        default: "Workout"
        }
    }
}

/// Sample data for the simulator (`-LarderHealthFixture`) and previews.
struct FixtureHealth: HealthSource {
    var snapshotValue: HealthSnapshot = .sample
    var isAvailable: Bool { true }
    func needsRequest() async -> Bool { false }
    func requestAccess() async {}
    func snapshot() async -> HealthSnapshot { snapshotValue }
    func saveFood(id: String, name: String, nutrition: Nutrition, date: Date) async -> Bool { true }
    func deleteFood(id: String) async {}
    func workoutDetail(id: UUID) async -> WorkoutDetail? {
        snapshotValue.workouts.first { $0.healthID == id }.map(WorkoutDetail.sample)
    }
}

extension HealthSnapshot {
    static var sample: HealthSnapshot {
        let now = Date.now
        let weights = [84.9, 84.4, 84.8, 84.5, 84.3, 84.7].enumerated().map { index, kg in
            WeightSample(date: now.addingTimeInterval(-Double(index) * 86_400 - 3_600), kg: kg)
        }
        // 8 weeks of weigh-ins, coming down about 0.48 kg a week with day-to-day swings.
        let swings: [Double] = [0.3, -0.2, 0.1, -0.3, 0.2, 0, -0.1]
        let history: [WeightSample] = (7..<56).map { back in
            let days = Double(back)
            let kg: Double = 84.6 + days * 0.069 + swings[back % 7]
            return WeightSample(date: now.addingTimeInterval(-days * 86_400 - 3_600), kg: (kg * 10).rounded() / 10)
        }
        let calendar = TrainingPlanner.calendar
        let monday = TrainingPlanner.weekStart(for: now, calendar: calendar)
        var workouts: [WorkoutRecord] = []
        for week in 0..<8 {
            guard let start = calendar.date(byAdding: .weekOfYear, value: -week, to: monday) else { continue }
            let plan: [(Int, WorkoutActivity, Int, Bool)] = [(0, .strength, 32, false), (1, .walk, 44, false),
                                                             (2, .hiit, 20, true), (4, .strength, 30, false), (5, .cycle, 58, false)]
            for (offset, activity, minutes, plus) in plan where week > 0 || offset == 0 {
                // A few missed ones, so it isn't perfect.
                if (week + offset) % 6 == 5 { continue }
                guard let day = calendar.date(byAdding: .day, value: offset, to: start), day <= now else { continue }
                workouts.append(WorkoutRecord(start: day.addingTimeInterval(7 * 3600), minutes: minutes, activity: activity,
                                              isFitnessPlus: plus, kcal: minutes * 8, healthID: UUID()))
            }
        }
        let daily: [DayValue] = (0..<56).map { back in
            let date = calendar.startOfDay(for: now.addingTimeInterval(-Double(back) * 86_400))
            return DayValue(date: date, value: Double(420 + (back * 53) % 240))
        }
        return HealthSnapshot(weights: weights + history, heightCm: 180,
                              birth: DateComponents(year: 1991, month: 3, day: 14), sex: .male,
                              averageActiveKcal: 420, todayActiveKcal: 520,
                              todayWorkout: Workout(minutes: 32, name: "Strength training"),
                              workouts: workouts, dailyActive: daily,
                              dailySteps: daily.map { DayValue(date: $0.date, value: $0.value * 16) })
    }
}

/// App-wide Health state for Today and Goal setup.
@MainActor
@Observable
final class HealthModel {
    enum Status: Equatable {
        case unavailable, notAsked, asked
    }

    private(set) var status: Status = .notAsked
    /// What Health returned, every workout included.
    private var raw = HealthSnapshot()
    /// Workouts the person hid (LARD-141), by `WorkoutMatch.key`. Kept on this phone; Health keeps them.
    private(set) var hiddenKeys: Set<String>
    private(set) var isLoading = false
    @ObservationIgnored private let source: any HealthSource
    @ObservationIgnored private let defaults: UserDefaults

    static let hiddenKey = "training.hiddenWorkouts"

    /// What the screens use: Health's data without the hidden workouts, so a hidden accidental
    /// start doesn't tick off a planned session or show in Progress. Calorie burn comes from Health's
    /// active energy, so hiding a workout never changes it.
    var snapshot: HealthSnapshot {
        guard !hiddenKeys.isEmpty else { return raw }
        var shown = raw
        shown.workouts.removeAll { hiddenKeys.contains(WorkoutMatch.key($0)) }
        return shown
    }

    /// The day's hidden workouts, so they can be shown again.
    func hiddenWorkouts(on day: Date, calendar: Calendar = TrainingPlanner.calendar) -> [WorkoutRecord] {
        raw.workouts.filter { hiddenKeys.contains(WorkoutMatch.key($0)) && calendar.isDate($0.start, inSameDayAs: day) }
            .sorted { $0.start < $1.start }
    }

    func hide(_ workout: WorkoutRecord) {
        hiddenKeys.insert(WorkoutMatch.key(workout))
        defaults.set(Array(hiddenKeys).sorted(), forKey: Self.hiddenKey)
    }

    func unhide(_ workout: WorkoutRecord) {
        hiddenKeys.remove(WorkoutMatch.key(workout))
        defaults.set(Array(hiddenKeys).sorted(), forKey: Self.hiddenKey)
    }

    init(source: (any HealthSource)? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hiddenKeys = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
        if let source {
            self.source = source
        } else if ClaudeFixtures.enabled("-LarderHealthFixture") {
            self.source = FixtureHealth()
        } else {
            self.source = AppleHealth()
        }
        if !self.source.isAvailable { status = .unavailable }
    }

    /// "Connected" in the sense the design means: permission has been asked and some data came back.
    var isConnected: Bool { status == .asked && !snapshot.isEmpty }

    func refresh() async {
        guard source.isAvailable else { status = .unavailable; return }
        isLoading = true
        defer { isLoading = false }
        status = await source.needsRequest() ? .notAsked : .asked
        if status == .asked { raw = await source.snapshot() }
    }

    func connect() async {
        await source.requestAccess()
        await refresh()
    }

    /// Writes a logged entry to Apple Health. Logging never depends on this succeeding.
    func save(_ entry: FoodLogEntry) async -> Bool {
        await source.saveFood(id: entry.healthID, name: entry.name, nutrition: entry.nutrition, date: entry.loggedAt)
    }

    func remove(healthID: String) async {
        await source.deleteFood(id: healthID)
    }

    func save(_ water: WaterEntry) async -> Bool {
        await source.saveWater(id: water.healthID, ml: water.ml, date: water.loggedAt)
    }

    func removeWater(healthID: String) async {
        await source.deleteWater(id: healthID)
    }

    func detail(for workout: WorkoutRecord) async -> WorkoutDetail? {
        guard let id = workout.healthID else { return nil }
        return await source.workoutDetail(id: id)
    }

    static func preview(_ snapshot: HealthSnapshot = .sample, defaults: UserDefaults = .standard) -> HealthModel {
        let model = HealthModel(source: FixtureHealth(snapshotValue: snapshot), defaults: defaults)
        model.status = .asked
        model.raw = snapshot
        return model
    }
}
