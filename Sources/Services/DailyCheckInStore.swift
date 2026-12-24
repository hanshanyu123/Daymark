import Foundation
import SwiftData

@MainActor
enum DailyCheckInStore {
    static func canCheckIn(_ item: ActionItem, on date: Date, weeks: WeekCalculator = .init()) -> Bool {
        item.trackingKind == .count && !item.isArchived && item.weekKey == weeks.key(for: date)
            && (item.scope == .week || item.isScheduled(on: date, weeks: weeks))
    }

    static func set(_ checkedIn: Bool, for item: ActionItem, on date: Date, note: String = "",
                    in context: ModelContext, weeks: WeekCalculator = .init()) throws -> Bool {
        guard canCheckIn(item, on: date, weeks: weeks) else { return false }

        let existing = try checkIn(for: item.id, on: date, in: context, weeks: weeks)

        switch (checkedIn, existing) {
        case (true, nil):
            let session = StudySession(title: item.title, summary: note.ledgerTrimmed, categoryName: item.categoryName,
                                       colorToken: item.colorToken, startedAt: date, endedAt: date, durationSeconds: 0,
                                       countDelta: 1, source: .quickCheckIn, actionItemId: item.id, goalId: item.goal?.id)
            session.weekKey = item.weekKey
            context.insert(session)
        case (false, let existing?):
            if existing.isLegacyWatchWorkout || existing.isTimedWorkout ||
                existing.durationSeconds != 0 || existing.startedAt != existing.endedAt {
                existing.countDelta = 0
            } else {
                SessionCalendarSync.queueDeletion(of: existing, in: context)
                context.delete(existing)
            }
        default:
            return false
        }
        try LedgerStore.save(context)
        return true
    }
    static func deleteRecord(_ session: StudySession, in context: ModelContext,
                             weeks: WeekCalculator = .init()) throws {
        if session.countDelta > 0, (session.isTimedWorkout || session.isLegacyWatchWorkout),
           let actionID = session.actionItemId {
            let linkedID: UUID? = actionID
            let first = weeks.calendar.startOfDay(for: session.startedAt)
            let next = weeks.day(first, shiftedBy: 1)
            let matches = try context.fetch(FetchDescriptor<StudySession>(predicate: #Predicate {
                $0.actionItemId == linkedID && $0.startedAt >= first && $0.startedAt < next
            }, sortBy: [SortDescriptor(\.startedAt), SortDescriptor(\.createdAt)]))
                .filter { $0.id != session.id }
            if !matches.contains(where: { $0.countDelta > 0 }) {
                matches.first { $0.isTimedWorkout || $0.isLegacyWatchWorkout }?.countDelta = 1
            }
        }
        SessionCalendarSync.queueDeletion(of: session, in: context)
        context.delete(session)
        try LedgerStore.save(context)
    }

    static func hasCheckIn(for actionID: UUID, on date: Date, in context: ModelContext,
                           weeks: WeekCalculator = .init()) throws -> Bool {
        try checkIn(for: actionID, on: date, in: context, weeks: weeks) != nil
    }

    private static func checkIn(for actionID: UUID, on date: Date, in context: ModelContext,
                                weeks: WeekCalculator) throws -> StudySession? {
        let id: UUID? = actionID
        let first = weeks.calendar.startOfDay(for: date)
        let next = weeks.day(first, shiftedBy: 1)
        var matching = FetchDescriptor<StudySession>(predicate: #Predicate {
            $0.actionItemId == id && $0.countDelta > 0 && $0.startedAt >= first && $0.startedAt < next
        }, sortBy: [SortDescriptor(\.startedAt, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)])
        matching.fetchLimit = 1
        return try context.fetch(matching).first
    }

}

extension ActionItem {
    func isScheduled(on date: Date, weeks: WeekCalculator) -> Bool {
        if scope == .today, let scheduledDay, weeks.calendar.isDate(scheduledDay, inSameDayAs: date) { return true }
        guard hasSchedule, let start = scheduledStart, let end = scheduledEnd, end > start else { return false }
        let first = weeks.calendar.startOfDay(for: date)
        return start < weeks.day(first, shiftedBy: 1) && end > first
    }
}
