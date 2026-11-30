import Foundation

/// What Larder needs to know about one reminder in the shopping list.
struct ReminderSnapshot: Equatable, Sendable {
    var externalID: String
    var title: String
    var notes: String?
    var isCompleted: Bool

    /// Larder only ever changes or removes reminders it added itself (CLAUDE.md).
    var isFromLarder: Bool { notes?.contains(ReminderPlanner.marker) == true }
}

struct ReminderActions: Equatable, Sendable {
    /// List items that need a reminder made.
    var create: [ShoppingItem.ID] = []
    /// Larder's reminders whose amount changed: (reminder, new title).
    var retitle: [ReminderRetitle] = []
    /// Larder's open reminders for things no longer on the list.
    var remove: [String] = []
    /// Reminders to tick, because the item was ticked in Larder.
    var complete: [String] = []
    /// List items ticked in Reminders: they go into the basket and the pantry.
    var bought: [ShoppingItem.ID] = []
}

struct ReminderRetitle: Equatable, Sendable {
    var externalID: String
    var title: String
}

/// Works out how to bring a Reminders list and the shopping list together. Pure, so it's tested.
///
/// Rules:
/// - Every item still to buy gets one reminder (made once; if the person deletes it in Reminders, it isn't made again).
/// - Ticked in Reminders → bought in Larder (and into the pantry). Ticked in Larder → ticked in Reminders.
/// - Larder only edits or removes reminders it added (marked in the notes), and never removes ticked ones.
///   Reminders the person typed in are left alone.
enum ReminderPlanner {
    static let marker = "Added by Larder"

    static func notes(for item: ShoppingItem) -> String {
        [item.note, marker].compactMap { $0 }.joined(separator: "\n")
    }

    static func actions(items: [ShoppingItem], reminders: [ReminderSnapshot]) -> ReminderActions {
        var actions = ReminderActions()
        let byID = Dictionary(reminders.map { ($0.externalID, $0) }, uniquingKeysWith: { first, _ in first })
        var linked = Set<String>()

        for item in items where !item.isDismissed {
            guard let reminderID = item.reminderID else {
                if !item.isBought { actions.create.append(item.id) }
                continue
            }
            linked.insert(reminderID)
            guard let reminder = byID[reminderID] else { continue } // deleted in Reminders: leave it be
            if item.isBought {
                if !reminder.isCompleted { actions.complete.append(reminderID) }
            } else if reminder.isCompleted {
                actions.bought.append(item.id)
            } else if reminder.isFromLarder, reminder.title != item.displayText {
                actions.retitle.append(ReminderRetitle(externalID: reminderID, title: item.displayText))
            }
        }

        for reminder in reminders where reminder.isFromLarder && !reminder.isCompleted && !linked.contains(reminder.externalID) {
            actions.remove.append(reminder.externalID)
        }
        return actions
    }
}
