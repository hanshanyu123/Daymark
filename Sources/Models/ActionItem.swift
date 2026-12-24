import Foundation
import SwiftData

@Model
final class ActionItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var categoryName: String
    var colorToken: String
    var scopeRaw: String
    var weekKey: String
    var scheduledDay: Date?
    var trackingKindRaw: String
    var targetValue: Int
    var isCompleted = false
    var hasSchedule = false
    var isAllDay = false
    var scheduledStart: Date?
    var scheduledEnd: Date?
    var calendarEventIdentifier: String?
    var calendarLookupStart: Date?
    var calendarSyncStatusRaw = "none"
    var goal: Goal?
    var sortOrder: Int
    var createdAt: Date
    var isArchived = false
    var isSample = false
    var rolledFromId: UUID?
    var dailyTargetMinutes: Int?
    var weeklyTemplateId: UUID?

    var scope: ActionScope { ActionScope(rawValue: scopeRaw) ?? .today }
    var trackingKind: TrackingKind { TrackingKind(rawValue: trackingKindRaw) ?? .check }

    init(title: String, notes: String = "", categoryName: String = "", colorToken: ColorToken = .blue,
         scope: ActionScope, weekKey: String, scheduledDay: Date? = nil,
         trackingKind: TrackingKind = .check, targetValue: Int = 1, sortOrder: Int = 0) {
        id = UUID()
        self.title = title
        self.notes = notes
        self.categoryName = categoryName
        self.colorToken = colorToken.rawValue
        scopeRaw = scope.rawValue
        self.weekKey = weekKey
        self.scheduledDay = scheduledDay
        trackingKindRaw = trackingKind.rawValue
        self.targetValue = targetValue
        self.sortOrder = sortOrder
        createdAt = .now
    }
}
