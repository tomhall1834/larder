import Foundation
import SwiftData
import Testing
@testable import Larder

/// Removing the day's planned session only makes a rest day when nothing else is planned (Tommy, 07/12).
@MainActor
@Suite struct RemoveSessionTests {
    private let calendar = TrainingPlanner.calendar
    private var monday: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))! }

    @Test func aloneItBecomesARestDay() throws {
        let container = PrivateStore.makeContainer(inMemory: true)
        let context = container.mainContext
        TrainingRecords.removeMain(on: monday, extras: [], context: context)
        let changes = try context.fetch(FetchDescriptor<SessionChange>())
        #expect(changes.map(\.kind) == [.rest])
    }

    @Test func withAnotherSessionThatOneTakesItsPlace() throws {
        let container = PrivateStore.makeContainer(inMemory: true)
        let context = container.mainContext
        TrainingRecords.saveExtra(.walk, custom: nil, on: monday, replacing: nil, context: context)
        let extras = try context.fetch(FetchDescriptor<ExtraSession>())
        TrainingRecords.setExtraDone(true, extra: extras[0], context: context)
        TrainingRecords.removeMain(on: monday, extras: extras, context: context)
        #expect(try context.fetch(FetchDescriptor<SessionChange>()).map(\.kind) == [.walk])
        #expect(try context.fetch(FetchDescriptor<ExtraSession>()).isEmpty)
        // It was done, so the day's session stays done.
        #expect(try context.fetch(FetchDescriptor<SessionMark>()).map(\.day) == [calendar.startOfDay(for: monday)])
    }
}
