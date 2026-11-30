import Foundation
import Observation

struct HouseholdMember: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var isOwner: Bool
    var isYou: Bool
}

/// Who shares the pantry, plan, recipes and shopping list.
///
/// Backed by a CKShare on the household root once CloudKit is on
/// (see docs/decisions.md). Until the sharing spike has run on the paid
/// developer account, this is local-only: just you, and invites are off.
@MainActor
@Observable
final class HouseholdModel {
    private(set) var members: [HouseholdMember]
    private(set) var sharingAvailable: Bool

    init(members: [HouseholdMember] = [.you], sharingAvailable: Bool = false) {
        self.members = members
        self.sharingAvailable = sharingAvailable
    }

    var you: HouseholdMember? { members.first(where: \.isYou) }

    /// You can leave a household someone else owns. The owner stops sharing instead.
    var canLeave: Bool { sharingAvailable && you?.isOwner == false }
    var canInvite: Bool { sharingAvailable && you?.isOwner == true }
}

extension HouseholdMember {
    static let you = HouseholdMember(id: "me", name: "You", isOwner: true, isYou: true)
}
