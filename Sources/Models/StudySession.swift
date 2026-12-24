import Foundation
import SwiftData

@Model
final class StudySession {
    @Attribute(.unique) var id: UUID
    var title: String
    var summary: String
    var categoryName: String
    var colorToken: String
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Int
    var countDelta: Int
    var sourceRaw: String
    var weekKey: String
    var actionItemId: UUID?
    var goalId: UUID?
    var calendarEventIdentifier: String?
    var calendarLookupStart: Date?
    var calendarSyncStatusRaw = "none"
    var createdAt: Date
    var isSample = false
    var importedEntryId: String?
    var segmentsJSON: String = ""
    var calendarEventIdentifiersJSON: String = ""

    init(id: UUID = UUID(), title: String, summary: String, categoryName: String,
         colorToken: String = "blue", startedAt: Date, endedAt: Date, durationSeconds: Int,
         countDelta: Int = 0, source: SessionSource, actionItemId: UUID? = nil, goalId: UUID? = nil) {
        self.id = id
        self.title = title
        self.summary = summary
        self.categoryName = categoryName
        self.colorToken = colorToken
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(0, durationSeconds)
        self.countDelta = countDelta
        sourceRaw = source.rawValue
        weekKey = WeekCalculator().key(for: startedAt)
        self.actionItemId = actionItemId
        self.goalId = goalId
        createdAt = .now
    }
}
