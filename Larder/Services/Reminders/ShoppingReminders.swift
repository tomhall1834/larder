import EventKit
import Foundation
import Observation
import os

/// Keeps the shopping list and a Reminders list in step (EventKit).
/// The list is the person's choice, default "Shopping", remembered on this phone
/// (Reminders list ids differ between devices). Share that list in Reminders so
/// both of you see it.
@MainActor
@Observable
final class ShoppingReminders {
    enum Access: Equatable {
        case notAsked, granted, denied
    }

    struct ReminderList: Identifiable, Hashable {
        var id: String
        var title: String
    }

    static let defaultListName = "Shopping"
    private static let listKey = "shopping.remindersListID"
    private static let enabledKey = "shopping.remindersEnabled"
    private static let log = Logger(subsystem: "com.tommyhall.Larder", category: "Reminders")

    private(set) var permission: Access
    private(set) var lists: [ReminderList] = []
    private(set) var isSyncing = false
    private(set) var lastMessage: String?

    @ObservationIgnored private let eventStore = EKEventStore()
    @ObservationIgnored private let defaults: UserDefaults

    /// True once the person has sent the list to Reminders; after that it syncs whenever the Shop tab opens.
    var isEnabled: Bool {
        get { access(keyPath: \.isEnabled); return defaults.bool(forKey: Self.enabledKey) }
        set { withMutation(keyPath: \.isEnabled) { defaults.set(newValue, forKey: Self.enabledKey) } }
    }

    var selectedListID: String? {
        get { access(keyPath: \.selectedListID); return defaults.string(forKey: Self.listKey) }
        set { withMutation(keyPath: \.selectedListID) { defaults.set(newValue, forKey: Self.listKey) } }
    }

    var selectedList: ReminderList? {
        lists.first { $0.id == selectedListID } ?? lists.first { $0.title == Self.defaultListName }
    }

    /// For the button: the chosen list's name, or the default it will use or make.
    var listName: String { selectedList?.title ?? Self.defaultListName }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: permission = .granted
        case .notDetermined: permission = .notAsked
        default: permission = .denied
        }
        if permission == .granted { loadLists() }
    }

    func requestAccess() async {
        do {
            permission = try await eventStore.requestFullAccessToReminders() ? .granted : .denied
        } catch {
            Self.log.error("Reminders access request failed: \(error.localizedDescription, privacy: .public)")
            permission = .denied
        }
        if permission == .granted { loadLists() }
    }

    func loadLists() {
        lists = eventStore.calendars(for: .reminder)
            .filter(\.allowsContentModifications)
            .map { ReminderList(id: $0.calendarIdentifier, title: $0.title) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func choose(_ list: ReminderList) {
        selectedListID = list.id
    }

    /// Pushes the list to Reminders and pulls back anything ticked there.
    /// Items ticked in Reminders are marked bought (not added to the larder until added or scanned).
    func sync(_ store: HouseholdStore) async {
        guard !isSyncing else { return }
        if permission == .notAsked { await requestAccess() }
        guard permission == .granted else {
            lastMessage = "Stockfit can't see your reminders. Turn on Reminders for Stockfit in Settings."
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let calendar = try listCalendar()
            selectedListID = calendar.calendarIdentifier
            isEnabled = true

            let snapshots = await fetchSnapshots(in: calendar)
            let actions = ReminderPlanner.actions(items: store.shopping, reminders: snapshots)

            for id in actions.bought { try store.setBought(id, true) }

            var created: [ShoppingItem.ID: String] = [:]
            var made: [(ShoppingItem.ID, EKReminder)] = []
            for id in actions.create {
                guard let item = store.shopping.first(where: { $0.id == id }) else { continue }
                let reminder = EKReminder(eventStore: eventStore)
                reminder.calendar = calendar
                reminder.title = item.displayText
                reminder.notes = ReminderPlanner.notes(for: item)
                try eventStore.save(reminder, commit: false)
                made.append((id, reminder))
            }
            for change in actions.retitle {
                guard let reminder = reminder(change.externalID, in: calendar) else { continue }
                reminder.title = change.title
                try eventStore.save(reminder, commit: false)
            }
            for externalID in actions.complete {
                guard let reminder = reminder(externalID, in: calendar) else { continue }
                reminder.isCompleted = true
                try eventStore.save(reminder, commit: false)
            }
            for externalID in actions.remove {
                guard let reminder = reminder(externalID, in: calendar), !reminder.isCompleted,
                      reminder.notes?.contains(ReminderPlanner.marker) == true else { continue }
                try eventStore.remove(reminder, commit: false)
            }
            try eventStore.commit()

            for (id, reminder) in made {
                if let externalID = reminder.calendarItemExternalIdentifier { created[id] = externalID }
            }
            if !created.isEmpty { try store.setReminderIDs(created) }

            var parts: [String] = []
            if !made.isEmpty { parts.append("Added \(made.count) to \(calendar.title)") }
            if !actions.bought.isEmpty { parts.append("\(actions.bought.count) ticked in Reminders marked bought") }
            lastMessage = parts.isEmpty ? "\(calendar.title) is up to date" : parts.joined(separator: ". ")
        } catch {
            eventStore.reset()
            Self.log.error("Reminders sync failed: \(error.localizedDescription, privacy: .public)")
            lastMessage = "Couldn't update Reminders. Please try again."
        }
    }

    /// Ticking in the app ticks the reminder too (and unticking unticks it).
    func setCompleted(_ item: ShoppingItem, _ completed: Bool) {
        guard permission == .granted, let externalID = item.reminderID,
              let calendar = try? listCalendar(createIfMissing: false),
              let reminder = reminder(externalID, in: calendar) else { return }
        reminder.isCompleted = completed
        do { try eventStore.save(reminder, commit: true) } catch {
            Self.log.error("Couldn't update a reminder: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: EventKit

    private enum SyncError: Error { case noSource, noList }

    /// The chosen list, else one called "Shopping", else a new "Shopping" list.
    private func listCalendar(createIfMissing: Bool = true) throws -> EKCalendar {
        if let id = selectedListID, let calendar = eventStore.calendar(withIdentifier: id) { return calendar }
        if let existing = eventStore.calendars(for: .reminder).first(where: { $0.title == Self.defaultListName }) {
            return existing
        }
        guard createIfMissing else { throw SyncError.noList }
        let calendar = EKCalendar(for: .reminder, eventStore: eventStore)
        calendar.title = Self.defaultListName
        guard let source = eventStore.defaultCalendarForNewReminders()?.source ?? eventStore.sources.first(where: {
            $0.sourceType == .calDAV || $0.sourceType == .local
        }) else { throw SyncError.noSource }
        calendar.source = source
        try eventStore.saveCalendar(calendar, commit: true)
        loadLists()
        return calendar
    }

    private func reminder(_ externalID: String, in calendar: EKCalendar) -> EKReminder? {
        eventStore.calendarItems(withExternalIdentifier: externalID)
            .compactMap { $0 as? EKReminder }
            .first { $0.calendar?.calendarIdentifier == calendar.calendarIdentifier }
    }

    private func fetchSnapshots(in calendar: EKCalendar) async -> [ReminderSnapshot] {
        let predicate = eventStore.predicateForReminders(in: [calendar])
        return await withCheckedContinuation { continuation in
            // EventKit calls back on its own queue: @Sendable keeps this closure off the main actor.
            eventStore.fetchReminders(matching: predicate) { @Sendable reminders in
                let snapshots = (reminders ?? []).compactMap { reminder -> ReminderSnapshot? in
                    guard let id = reminder.calendarItemExternalIdentifier else { return nil }
                    return ReminderSnapshot(externalID: id, title: reminder.title ?? "",
                                            notes: reminder.notes, isCompleted: reminder.isCompleted)
                }
                continuation.resume(returning: snapshots)
            }
        }
    }
}
