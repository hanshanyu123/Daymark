import Foundation
import SwiftData

@Model
final class WeeklyTemplate {
    @Attribute(.unique) var id: UUID
    var title: String
    var categoryName: String
    var colorToken: String
    var trackingKindRaw: String
    var targetValue: Int
    var dailyTargetMinutes: Int?
    var importedTimerEnabled: Bool?
    var notes: String = ""
    var goalId: UUID?
    var sortOrder: Int
    var isSample = false

    var trackingKind: TrackingKind { TrackingKind(rawValue: trackingKindRaw) ?? .check }

    init(title: String, categoryName: String, kind: TrackingKind, target: Int,
         dailyTargetMinutes: Int? = nil, sortOrder: Int = 0) {
        id = UUID()
        self.title = title
        self.categoryName = categoryName
        colorToken = LedgerCategory.color(for: categoryName).rawValue
        trackingKindRaw = kind.rawValue
        targetValue = target
        self.dailyTargetMinutes = dailyTargetMinutes
        self.sortOrder = sortOrder
    }

    @MainActor
    func makeAction(weekKey: String, in context: ModelContext, goal: Goal? = nil) -> ActionItem {
        let item = ActionItem(title: title, notes: notes, categoryName: categoryName,
                              colorToken: ColorToken(rawValue: colorToken) ?? .blue,
                              scope: .week, weekKey: weekKey, trackingKind: trackingKind,
                              targetValue: targetValue, sortOrder: sortOrder)
        item.dailyTargetMinutes = dailyTargetMinutes
        item.weeklyTemplateId = id
        item.isSample = isSample
        context.insert(item)
        item.goal = goal
        return item
    }
}

@MainActor
enum TemplateStore {
    static func materialize(weekKey: String, in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<ActionItem>(predicate: #Predicate { $0.weekKey == weekKey }))
        let templates = try context.fetch(FetchDescriptor<WeeklyTemplate>())
        let goals = try context.fetch(FetchDescriptor<Goal>())
        let present = Set(existing.compactMap(\.weeklyTemplateId))
        for template in templates where !present.contains(template.id) {
            _ = template.makeAction(weekKey: weekKey, in: context,
                                    goal: goals.first { $0.id == template.goalId && !$0.isArchived })
        }
        if context.hasChanges { try LedgerStore.save(context) }
    }

    static func deleteSamples(in context: ModelContext, weeks: WeekCalculator = .init()) throws {
        let actions = try context.fetch(FetchDescriptor<ActionItem>())
        let candidates = actions.filter { !$0.isSample }
        let sessions = try context.fetch(FetchDescriptor<StudySession>())
        let personalByAction = Dictionary(grouping: sessions.filter { !$0.isSample }, by: \.actionItemId)

        for row in actions where row.isSample {
            let personal = personalByAction[row.id] ?? []
            var hasUnreplacedRecord = false
            for session in personal {
                if let target = DefaultTaskLinker.replacement(for: session, in: candidates, weeks: weeks) {
                    DefaultTaskLinker.link(session, to: target)
                } else {
                    hasUnreplacedRecord = true
                }
            }
            LedgerStore.queueCalendarDeletion(id: row.id, identifier: row.calendarEventIdentifier,
                                              lookup: row.calendarLookupStart, in: context)
            if hasUnreplacedRecord {
                // This task now represents real work. Keep its ID and remove the sample schedule and template.
                row.isSample = false
                row.weeklyTemplateId = nil
                row.hasSchedule = false
                row.isAllDay = false
                row.scheduledStart = nil
                row.scheduledEnd = nil
                row.calendarEventIdentifier = nil
                row.calendarLookupStart = nil
                row.calendarSyncStatusRaw = "none"
            } else {
                context.delete(row)
            }
        }

        for row in sessions where row.isSample {
            SessionCalendarSync.queueDeletion(of: row, in: context)
            context.delete(row)
        }
        for row in try context.fetch(FetchDescriptor<Goal>()) where row.isSample { context.delete(row) }
        for row in try context.fetch(FetchDescriptor<WeeklyTemplate>()) where row.isSample { context.delete(row) }
    }
}
