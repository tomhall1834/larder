import OSLog
import Foundation
import SwiftData

/// A saved goal. Private to this person (SwiftData, CloudKit private database).
/// Every property is defaulted, and there are no unique constraints, so CloudKit can mirror it.
/// Each save adds a record, so the 2-weekly review can look back at earlier targets.
@Model
final class GoalRecord {
    var createdAt: Date = Date.now
    var startWeightKg: Double = 0
    var goalWeightKg: Double = 0
    var heightCm: Double = 0
    var age: Int = 0
    var sexRaw: String = BiologicalSex.other.rawValue
    var rateKgPerWeek: Double = WeightLossRate.recommended.rawValue
    var maintenanceKcal: Int = 0
    var targetKcal: Int = 0
    var floorApplied: Bool = false
    /// When the target is next compared with the weight trend (every 2 weeks).
    var reviewAt: Date = Date.now

    init(profile: BodyProfile, goalWeightKg: Double, rate: WeightLossRate, plan: CaloriePlan, now: Date = .now) {
        createdAt = now
        startWeightKg = profile.weightKg
        self.goalWeightKg = goalWeightKg
        heightCm = profile.heightCm
        age = profile.age
        sexRaw = profile.sex.rawValue
        rateKgPerWeek = rate.rawValue
        maintenanceKcal = plan.maintenanceKcal
        targetKcal = plan.targetKcal
        floorApplied = plan.floorApplied
        reviewAt = Calendar.current.date(byAdding: .day, value: 14, to: now) ?? now
    }

    var sex: BiologicalSex { BiologicalSex(rawValue: sexRaw) ?? .other }
    var rate: WeightLossRate { WeightLossRate(rawValue: rateKgPerWeek) ?? .recommended }
    /// The target the app uses. Never below the floor, even for a record saved by an older
    /// version or changed in iCloud (guardrails, rule 2).
    var dailyTargetKcal: Int { CalorieTarget.safeTarget(targetKcal, sex: sex) }
    var macros: MacroGrams { CalorieTarget.macros(targetKcal: dailyTargetKcal) }

    var todayGoal: TodayGoal {
        TodayGoal(profile: BodyProfile(weightKg: startWeightKg, heightCm: heightCm, age: age, sex: sex),
                  kgPerWeek: rateKgPerWeek, isMaintaining: goalWeightKg >= startWeightKg - 0.1,
                  savedTargetKcal: targetKcal, maintenanceKcal: maintenanceKcal)
    }
}

/// One thing eaten. Private. Logging arrives in slice 2b; Today already adds these up.
@Model
final class FoodLogEntry {
    var loggedAt: Date = Date.now
    var name: String = ""
    var kcal: Int = 0
    var proteinG: Double = 0
    var carbsG: Double = 0
    var fatG: Double = 0
    /// "breakfast", "lunch", "dinner", "snack"
    var meal: String = "snack"
    /// How it was logged, e.g. "From your usuals", "Photo estimate", "Barcode".
    var source: String = ""
    /// For photo estimates: "low", "medium" or "high". Shown wherever the entry is.
    var confidence: String?
    /// e.g. "1½ portions", "150 g".
    var amount: String?
    /// Ties the entry to its Apple Health samples (sync identifier), so deleting it removes them.
    var healthID: String = UUID().uuidString
    /// For photo estimates: a small JPEG of the meal (see `FoodPhoto`). Private, like the entry,
    /// and kept outside the database file. Cleared after `FoodPhoto.keepDays`; the entry stays.
    @Attribute(.externalStorage) var photoJPEG: Data?

    init(name: String, kcal: Int, proteinG: Double = 0, carbsG: Double = 0, fatG: Double = 0,
         meal: String = "snack", source: String = "", loggedAt: Date = .now) {
        self.name = name
        self.kcal = kcal
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.meal = meal
        self.source = source
        self.loggedAt = loggedAt
    }

    var detail: String {
        let mealName = meal.prefix(1).uppercased() + meal.dropFirst()
        var parts = [mealName]
        if !source.isEmpty { parts.append(source) }
        if let confidence { parts.append("\(confidence) confidence") }
        return parts.joined(separator: " · ")
    }

    var nutrition: Nutrition { Nutrition(kcal: Double(kcal), protein: proteinG, carbs: carbsG, fat: fatG) }

    /// An unsaved copy, kept after a delete so Undo can put it back (LARD-105). A new Health ID,
    /// as the deleted one's samples are removed.
    func copy() -> FoodLogEntry {
        let entry = FoodLogEntry(name: name, kcal: kcal, proteinG: proteinG, carbsG: carbsG, fatG: fatG,
                                 meal: meal, source: source, loggedAt: loggedAt)
        entry.confidence = confidence
        entry.amount = amount
        entry.photoJPEG = photoJPEG
        return entry
    }
}

/// The private SwiftData store: goals and food logs, never shared with the household.
///
/// With `LARDER_CLOUDKIT = YES` it syncs to the person's own CloudKit private database, in a
/// separate container (`iCloud.com.tommyhall.Larder.Private`) so it never shares a zone with
/// the Core Data household store (docs/decisions.md, section 4).
enum PrivateStore {
    static let cloudKitContainerID = "iCloud.com.tommyhall.Larder.Private"
    static let modelTypes: [any PersistentModel.Type] = [GoalRecord.self, FoodLogEntry.self, Usual.self, FitnessPlanRecord.self, SessionMark.self, SessionChange.self, SavedExercise.self, ExtraSession.self, WaterEntry.self]
    static let schema = Schema(modelTypes)

    /// Where the store lives, pinned (14/12). SwiftData's default moves into the App Group's folder
    /// once the app has an App Group, which the paid team added: the food logs, goals and weight
    /// already in the app's own folder would then look gone. So the app's own folder is used
    /// whenever a store is there; a store only in the App Group's folder (an older simulator build)
    /// is kept where it is.
    static var storeURL: URL {
        let support = URL.applicationSupportDirectory
        let own = support.appending(path: "Private.store")
        if FileManager.default.fileExists(atPath: own.path(percentEncoded: false)) { return own }
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.tommyhall.Larder")?
            .appending(path: "Library/Application Support/Private.store"),
           FileManager.default.fileExists(atPath: group.path(percentEncoded: false)) {
            return group
        }
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return own
    }

    @MainActor
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        #if CLOUDKIT
        let cloudKit: ModelConfiguration.CloudKitDatabase = inMemory ? .none : .private(cloudKitContainerID)
        #else
        let cloudKit: ModelConfiguration.CloudKitDatabase = .none
        #endif
        let configuration = inMemory
            ? ModelConfiguration("Private", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: cloudKit)
            : ModelConfiguration("Private", schema: schema, url: storeURL, cloudKitDatabase: cloudKit)
        do {
            return try ModelContainer(for: schema, configurations: configuration)
        } catch {
            Logger(subsystem: "com.tommyhall.Larder", category: "PrivateStore")
                .error("Private store failed to open: \(error.localizedDescription, privacy: .public)")
            // Fall back to memory so the app still opens; nothing private is lost from disk.
            let memory = ModelConfiguration("Private", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            // swiftlint:disable:next force_try
            return try! ModelContainer(for: schema, configurations: memory)
        }
    }

    /// Housekeeping on launch: drops meal photos past their keep date.
    @MainActor
    static func tidy(_ container: ModelContainer) {
        FoodPhoto.prune(in: container.mainContext)
    }

    /// `-LarderUsualsFixture` (Debug only) adds the design's sample usuals when there are none.
    @MainActor
    static func seedUsualsIfAsked(in container: ModelContainer) {
        guard ClaudeFixtures.enabled("-LarderUsualsFixture") else { return }
        let context = container.mainContext
        guard ((try? context.fetchCount(FetchDescriptor<Usual>())) ?? 0) == 0 else { return }
        for usual in Usual.samples { context.insert(usual) }
        try? context.save()
    }

    /// `-LarderTrainingFixture` (Debug only): a plan in week 3, with 8 weeks of goal and logging history.
    @MainActor
    static func seedTrainingIfAsked(in container: ModelContainer) {
        guard ClaudeFixtures.enabled("-LarderTrainingFixture") else { return }
        let context = container.mainContext
        guard ((try? context.fetchCount(FetchDescriptor<FitnessPlanRecord>())) ?? 0) == 0 else { return }
        seedTraining(in: context)
        if ((try? context.fetchCount(FetchDescriptor<GoalRecord>())) ?? 0) == 0 {
            let profile = BodyProfile(weightKg: 88.4, heightCm: 180, age: 35, sex: .male)
            if case .success(let plan) = CalorieTarget.plan(profile: profile, goalWeightKg: 78, rate: .balanced,
                                                              averageActiveKcal: 420) {
                let start = Calendar.current.date(byAdding: .day, value: -52, to: .now) ?? .now
                let goal = GoalRecord(profile: profile, goalWeightKg: 78, rate: .balanced, plan: plan, now: start)
                goal.reviewAt = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
                context.insert(goal)
            }
        }
        try? context.save()
    }

    @MainActor
    private static func seedTraining(in context: ModelContext) {
        let calendar = TrainingPlanner.calendar
        let start = calendar.date(byAdding: .weekOfYear, value: -2, to: .now) ?? .now
        context.insert(FitnessPlanRecord(startDate: start, sessionsPerWeek: 5))
        // Logged days over 8 weeks, with gaps, so Progress has something to show.
        let today = calendar.startOfDay(for: .now)
        for back in 1...56 where back % 7 != 3 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            context.insert(FoodLogEntry(name: "Logged day", kcal: 1_780 + (back * 37) % 160, meal: "dinner",
                                        source: "Sample", loggedAt: day.addingTimeInterval(19 * 3600)))
        }
    }

    /// In memory, with a goal and a day's logging, for previews.
    @MainActor
    static func preview(withGoal: Bool = true, withLogs: Bool = true, withUsuals: Bool = true,
                        withTraining: Bool = true) -> ModelContainer {
        let container = makeContainer(inMemory: true)
        let context = container.mainContext
        if withGoal {
            let profile = BodyProfile(weightKg: 84.6, heightCm: 180, age: 35, sex: .male)
            if case .success(let plan) = CalorieTarget.plan(profile: profile, goalWeightKg: 78, rate: .balanced,
                                                              averageActiveKcal: 420) {
                context.insert(GoalRecord(profile: profile, goalWeightKg: 78, rate: .balanced, plan: plan))
            }
        }
        if withLogs {
            let today = Calendar.current.startOfDay(for: .now)
            context.insert(FoodLogEntry(name: "Porridge & banana", kcal: 380, proteinG: 12, carbsG: 64, fatG: 8,
                                        meal: "breakfast", source: "From your usuals",
                                        loggedAt: today.addingTimeInterval(8 * 3600)))
            let wrap = FoodLogEntry(name: "Chicken & spinach wrap", kcal: 540, proteinG: 38, carbsG: 48, fatG: 18,
                                    meal: "lunch", source: "Photo estimate",
                                    loggedAt: today.addingTimeInterval(13 * 3600))
            wrap.confidence = "medium"
            wrap.photoJPEG = FoodPhoto.jpeg(from: LogFoodModel.samplePhoto())
            context.insert(wrap)
        }
        if withUsuals {
            for usual in Usual.samples { context.insert(usual) }
        }
        if withTraining { seedTraining(in: context) }
        return container
    }
}
