import Foundation
import SwiftData

@Model
final class WeeklyReview {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var weekKey: String
    var highlights = ""
    var blockers = ""
    var nextWeekFocus = ""
    var completedAt: Date?
    var updatedAt: Date

    init(weekKey: String) {
        id = UUID()
        self.weekKey = weekKey
        updatedAt = .now
    }
}

// Stored in the same transaction as the local deletion, so permission loss
// or termination cannot discard a requested EventKit deletion.
@Model
final class PendingCalendarDeletion {
    var ownerId: UUID
    var identifier: String?
    var lookupStart: Date?

    init(ownerId: UUID, identifier: String?, lookupStart: Date?) {
        self.ownerId = ownerId
        self.identifier = identifier
        self.lookupStart = lookupStart
    }
}
