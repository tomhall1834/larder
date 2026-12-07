import Foundation
import Testing
@testable import Larder

/// LARD-94: the bundled exercise library and recipe book, used before Claude.
@MainActor
@Suite struct LibraryTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSinceReferenceDate: 818_000_000)
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    // MARK: Exercise library

    @Test func theExerciseLibraryIsBundledAndSound() {
        let library = ExerciseLibrary.bundled
        #expect(library.count >= 100)
        #expect(Set(library.map(\.key)).count == library.count)
        for exercise in library {
            #expect(!exercise.howTo.isEmpty)
            #expect((exercise.reps == nil) != (exercise.seconds == nil))
            #expect(Exercise.Move(rawValue: exercise.move) != nil)
            #expect((1...3).contains(exercise.level))
        }
    }

    @Test func kitAndGoalAreReadFromWhatWasTyped() {
        #expect(ExerciseLibrary.kit(from: "") == [.none, .outdoors, .dumbbells])
        let gym = ExerciseLibrary.kit(from: "Kettlebell at home and David Lloyd")
        #expect(gym.isSuperset(of: [.kettlebell, .gym, .pool, .cardioMachine]))
        #expect(ExerciseLibrary.kit(from: "nothing really") == [.none, .outdoors])
        #expect(ExerciseLibrary.focus(from: "burn belly fat").first == .core)
        #expect(ExerciseLibrary.focus(from: "stronger legs for skiing").starts(with: [.legs, .glutes]))
        #expect(ExerciseLibrary.spotNote(goal: "lose my belly")?.contains("can't be lost from one spot") == true)
        #expect(ExerciseLibrary.spotNote(goal: "get fitter") == nil)
    }

    @Test func aStrengthSessionUsesOnlyTheKitAndSuitsTheWeek() throws {
        let session = try #require(ExerciseLibrary.session(.strength, focus: [.core], kit: [.none], week: 1))
        let library = Dictionary(uniqueKeysWithValues: ExerciseLibrary.bundled.map { ($0.key, $0) })
        #expect(session.exercises.count >= 4)
        for exercise in session.exercises {
            let entry = try #require(library[ExerciseLibrary.key(exercise.name)])
            #expect(entry.kit.contains(.none))
            #expect(entry.level == 1)
            #expect(exercise.sets == 2)
        }
        let muscles = Set(session.exercises.compactMap { library[ExerciseLibrary.key($0.name)] }.flatMap(\.muscles))
        #expect(muscles.isSuperset(of: [.legs, .core]))
        #expect(session.title == "Core strength")
    }

    @Test func cardioDependsOnWhereYouCanGo() throws {
        let home = try #require(ExerciseLibrary.session(.cardio, kit: [.none, .outdoors], week: 3))
        #expect(home.exercises.count == 1)
        #expect(["Brisk walk", "Hill walk", "Easy run", "Run-walk intervals", "Cycle ride"].contains(home.title))
        #expect(ExerciseLibrary.session(.cardio, kit: [.none], week: 3)?.title == "Dance workout")
        #expect(ExerciseLibrary.session(.cardio, kit: [], week: 3) == nil)
    }

    @Test func typingAnExerciseBuildsSessionsAroundIt() {
        let options = ExerciseLibrary.options(for: "kettlebell swings", dayType: .strength,
                                              preferences: TrainingPreferences(kit: "kettlebell"), week: 4,
                                              library: ExerciseLibrary.bundled)
        #expect(!options.isEmpty)
        #expect(options.allSatisfy { $0.exercises.contains { $0.name.lowercased().contains("kettlebell swing") } })
        #expect(ExerciseLibrary.options(for: "zumba", dayType: .strength, preferences: .standard, week: 4,
                                        library: ExerciseLibrary.bundled).isEmpty)
        let plain = ExerciseLibrary.options(for: "", dayType: .walk, preferences: .standard, week: 1, library: ExerciseLibrary.bundled)
        #expect(plain.first?.type == .walk)
    }

    @Test func exercisesFromClaudeAreKeptOnceAndFoundByName() {
        let session = CustomSession(title: "Gym", type: .strength, minutes: 30, focus: "back",
                                    exercises: [CustomExercise(name: "Goblet squat", sets: 3, reps: 10, howTo: "", move: "squat"),
                                                CustomExercise(name: "Landmine press", sets: 3, reps: 8, howTo: "Press.", move: "press"),
                                                CustomExercise(name: "Landmine press", sets: 3, reps: 8, howTo: "Press.", move: "press")])
        let new = ExerciseLibrary.newExercises(in: session, library: ExerciseLibrary.bundled)
        #expect(new.map(\.name) == ["Landmine press"])
        #expect(new[0].fromClaude)
        // Found when typed, never picked on its own.
        #expect(ExerciseLibrary.matches("landmine", in: ExerciseLibrary.bundled + new).map(\.name) == ["Landmine press"])
        #expect(ExerciseLibrary.session(.strength, kit: [.none], library: new) == nil)
    }

    @Test func pickMyExercisesFillsEachDayFromTheLibrary() {
        let cal = TrainingPlanner.calendar
        let monday = cal.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        let dates = (0..<14).map { cal.date(byAdding: .day, value: $0, to: monday)! }
        let schedule = TrainingSchedule(dates: dates,
                                        setup: TrainingSetup(preferences: TrainingPreferences(goal: "burn belly fat")),
                                        planStart: monday, workouts: [], marked: [], today: monday, calendar: cal)
        let picks = TrainingPicks.fromLibrary(schedule, now: monday)
        let days = TrainingPicks.days(in: schedule, now: monday)
        #expect(picks.sessions.count == days.count)
        for (pick, day) in zip(picks.sessions, days) {
            #expect(pick.session.type == CustomSession.Kind(day.kind))
        }
        #expect(picks.note?.contains("one spot") == true)
    }

    // MARK: Recipe book

    @Test func theRecipeBookIsBundledInFull() {
        let book = RecipeBook.bundled
        #expect(book.count >= 30)
        #expect(book.allSatisfy { !$0.isOutline && $0.kcalPerServing != nil && $0.mealTypes?.isEmpty == false })
        for meal in [MealType.breakfast, .lunch, .dinner] { #expect(book.filter { $0.meals.contains(meal) }.count >= 5) }
        #expect(Set(book.map(\.id)).count == book.count)
    }

    @Test func takenOutAndThumbsDownMealsLeaveTheBook() {
        var disliked = RecipeBook.bundled[1]
        disliked.rating = .down
        let plan = [PlanEntry(day: day(-3), recipe: disliked, cookedAt: day(-3))]
        let removed: Set<String> = [RecipeMatching.normalised(RecipeBook.bundled[0].title)]
        let added = [Recipe(title: "Harissa chicken", ingredients: [], method: []), RecipeBook.bundled[2]]
        let book = RecipeBook.recipes(added: added, removed: removed, plan: plan)
        #expect(!book.contains { $0.title == RecipeBook.bundled[0].title })
        #expect(!book.contains { $0.title == RecipeBook.bundled[1].title })
        #expect(book.filter { $0.title == RecipeBook.bundled[2].title }.count == 1)
        #expect(book.last?.title == "Harissa chicken")
        #expect(RecipeBook.removedRecipes(added: added, removed: removed).map(\.title) == [RecipeBook.bundled[0].title])
    }

    @Test func planMyWeekFillsFromTheBookBeforeClaude() {
        let days = [DraftDay(day: day(0), slot: .breakfast), DraftDay(day: day(0), slot: .dinner),
                    DraftDay(day: day(1), slot: .dinner, locked: true)]
        let filled = RecipeBook.fill(days, book: RecipeBook.bundled, pantry: [], exclude: [], now: now, calendar: calendar)
        #expect(filled.filter { $0.recipe != nil }.count == 2)
        #expect(filled.allSatisfy { $0.recipe == nil || $0.reason == .book })
        let breakfast = filled.first { $0.slot == .breakfast }?.recipe
        #expect(breakfast?.meals.contains(.breakfast) == true)
        #expect(Set(filled.compactMap { $0.recipe?.title }).count == 2)
    }

    @Test func swapsOfferTheBookToo() {
        let known = MealSwap.known(for: DraftKey(day: day(1), slot: .dinner), plan: [], savedIdeas: [],
                                   book: RecipeBook.bundled, pantry: [], guide: WeekGuide(),
                                   week: WeekPlan.days(from: now, calendar: calendar), now: now, calendar: calendar)
        #expect(known.count == 3)
        #expect(known.allSatisfy { $0.reason == .book })
    }

    @Test func theBookIsSharedThroughTheHouseholdStore() throws {
        let store = HouseholdStore(kind: .inMemory)
        let outline = Recipe(title: "Harissa chicken", ingredients: [], method: [])
        #expect(try store.addToBook([outline, RecipeBook.bundled[0]]) == 1)   // bundled ones aren't added twice
        try store.removeFromBook(RecipeBook.bundled[3].title)
        store.reload()
        #expect(store.bookAdded.map(\.title) == ["Harissa chicken"])
        #expect(!store.recipeBook.contains { $0.title == RecipeBook.bundled[3].title })
        try store.restoreToBook(RecipeBook.bundled[3].title)
        #expect(store.recipeBook.contains { $0.title == RecipeBook.bundled[3].title })
        // The full recipe, once written, is kept in the book.
        var full = RecipeBook.bundled[5]
        full.id = outline.id
        full.title = "Harissa chicken"
        try store.updateRecipe(full)
        #expect(store.bookAdded.first?.isOutline == false)
        #expect(HouseholdSchema.currentVersion == 5)
        #expect(HouseholdSchema.model.entitiesByName["Household"]?.attributesByName["bookAddedJSON"] != nil)
    }

    @Test func searchingTheBook() {
        let found = RecipeBookFilter.apply(RecipeBook.bundled, search: "chickpea", meal: nil)
        #expect(found.contains { $0.title == "Chickpea and spinach curry" })
        #expect(RecipeBookFilter.apply(RecipeBook.bundled, search: "", meal: .breakfast).allSatisfy { $0.meals.contains(.breakfast) })
        #expect(RecipeBookText.refreshed(added: 0, failed: true).contains("Couldn't reach Claude"))
    }
}
