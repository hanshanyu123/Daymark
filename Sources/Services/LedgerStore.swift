import Foundation
import SwiftData

extension StudySession {
    var fact: SessionFact {
        SessionFact(startedAt: startedAt, weekKey: weekKey, durationSeconds: durationSeconds,
                    countDelta: countDelta, categoryName: categoryName, colorToken: colorToken,
                    actionItemId: actionItemId)
    }

    var displayTitle: String {
        let note = summary.ledgerTrimmed
        return note.isEmpty ? title : "\(title) · \(note)"
    }

    var calendarExport: ICSExporter.Event { calendarExports[0] }
}

extension ActionItem {
    func progress(with facts: [SessionFact]) -> ActionProgress {
        LedgerStatistics.progress(id: id, weekKey: weekKey, day: scope == .today ? scheduledDay : nil,
                                  kind: trackingKind, target: targetValue, manuallyComplete: isCompleted,
                                  facts: facts)
    }

    func dailyProgress(on date: Date, with facts: [SessionFact]) -> ActionProgress {
        if scope == .today { return progress(with: facts) }
        guard let dailyTargetMinutes, trackingKind == .duration else { return progress(with: facts) }
        return LedgerStatistics.progress(id: id, weekKey: weekKey, day: date, kind: .duration,
                                         target: dailyTargetMinutes, manuallyComplete: false, facts: facts)
    }

    func activity(on date: Date, with facts: [SessionFact]) -> Int {
        let today = facts.filter {
            $0.actionItemId == id && $0.weekKey == weekKey && Calendar.current.isDate($0.startedAt, inSameDayAs: date)
        }
        return today.reduce(0) { $0 + (trackingKind == .count ? $1.countDelta : $1.durationSeconds) }
    }

    var calendarExport: ICSExporter.Event? {
        guard hasSchedule, let start = scheduledStart, let end = scheduledEnd else { return nil }
        return ICSExporter.Event(id: id, title: title, notes: notes, start: start, end: end, allDay: isAllDay)
    }
}

@MainActor
enum LedgerStore {
    static func save(_ context: ModelContext) throws {
        do { try context.save() }
        catch { context.rollback(); throw error }
    }

    static func queueCalendarDeletion(id: UUID, identifier: String?, lookup: Date?, in context: ModelContext) {
        guard identifier != nil || lookup != nil else { return }
        context.insert(PendingCalendarDeletion(ownerId: id, identifier: identifier, lookupStart: lookup))
    }

    static func rollForward(_ actions: [ActionItem], facts: [SessionFact], weekOf date: Date,
                            in context: ModelContext, weeks: WeekCalculator = .init()) throws -> Int {
        let sourceKey = weeks.key(for: date)
        let next = weeks.week(date, shiftedBy: 1)
        let destinationKey = weeks.key(for: next)
        let existing = try context.fetch(FetchDescriptor<ActionItem>())
        let nextItems = existing.filter { $0.weekKey == destinationKey }
        var carried = Set(nextItems.compactMap(\.rolledFromId))
        var nextTemplates = Set(nextItems.compactMap(\.weeklyTemplateId))
        var created = 0
        for item in actions where item.weekKey == sourceKey && !item.isArchived {
            guard LedgerStatistics.eligibleForRollover(complete: item.progress(with: facts).complete,
                                                       source: item.id, carried: carried) else { continue }
            if let templateId = item.weeklyTemplateId {
                guard !nextTemplates.contains(templateId) else { continue }
                if let template = try context.fetch(FetchDescriptor<WeeklyTemplate>()).first(where: { $0.id == templateId }) {
                    _ = template.makeAction(weekKey: destinationKey, in: context, goal: item.goal)
                    nextTemplates.insert(templateId)
                    created += 1
                    continue
                }
            }
            let day = item.scheduledDay.map { weeks.day($0, shiftedBy: 7) }
            let copy = clone(item, assignedTo: destinationKey, day: day, in: context)
            copy.rolledFromId = item.id
            carried.insert(item.id)
            created += 1
        }
        try save(context)
        return created
    }

    static func clone(_ item: ActionItem, assignedTo key: String, day: Date?,
                      in context: ModelContext) -> ActionItem {
        let copy = ActionItem(title: item.title, notes: item.notes, categoryName: item.categoryName,
                              colorToken: ColorToken(rawValue: item.colorToken) ?? .blue,
                              scope: item.scope, weekKey: key, scheduledDay: day,
                              trackingKind: item.trackingKind, targetValue: item.targetValue,
                              sortOrder: item.sortOrder)
        context.insert(copy)
        copy.goal = item.goal
        copy.isSample = item.isSample
        copy.dailyTargetMinutes = item.dailyTargetMinutes
        return copy
    }
}
