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
        HKObjectType.workoutType(),
    ]

    /// Food logging (slice 2b) writes these.
    static let writeTypes: Set<HKSampleType> = [
        HKQuantityType(.dietaryEnergyConsumed),
        HKQuantityType(.dietaryProtein),
        HKQuantityType(.dietaryCarbohydrates),
        HKQuantityType(.dietaryFatTotal),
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
        return await HealthSnapshot(weights: weights, heightCm: height,
                                    birth: try? store.dateOfBirthComponents(),
                                    sex: sex(), averageActiveKcal: average,
                                    todayActiveKcal: today, todayWorkout: workout)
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

    // MARK: Reads

    private func weights() async -> [WeightSample] {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.bodyMass))],
                                            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 60)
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
}

extension HealthSnapshot {
    static var sample: HealthSnapshot {
        let now = Date.now
        let weights = [84.9, 84.4, 84.8, 84.5, 84.3, 84.7].enumerated().map { index, kg in
            WeightSample(date: now.addingTimeInterval(-Double(index) * 86_400 - 3_600), kg: kg)
        }
        return HealthSnapshot(weights: weights, heightCm: 180,
                              birth: DateComponents(year: 1991, month: 3, day: 14), sex: .male,
                              averageActiveKcal: 420, todayActiveKcal: 520,
                              todayWorkout: Workout(minutes: 32, name: "Strength training"))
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
    private(set) var snapshot = HealthSnapshot()
    private(set) var isLoading = false
    @ObservationIgnored private let source: any HealthSource

    init(source: (any HealthSource)? = nil) {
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
        if status == .asked { snapshot = await source.snapshot() }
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

    static func preview(_ snapshot: HealthSnapshot = .sample) -> HealthModel {
        let model = HealthModel(source: FixtureHealth(snapshotValue: snapshot))
        model.status = .asked
        model.snapshot = snapshot
        return model
    }
}
