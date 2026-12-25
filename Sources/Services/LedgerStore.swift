import Foundation
import SwiftData

extension StudySession {
    var displayTitle: String {
        let note = summary.ledgerTrimmed
        return note.isEmpty ? title : "\(title) · \(note)"
    }

    var calendarExport: ICSExporter.Event { calendarExports[0] }
}

extension ActionItem {
    func progress(with facts: [SessionFact]) -> ActionProgress {
        LedgerStatistics.progress(id: id, weekKey: weekKey,
                                  day: scope == .today && trackingKind != .duration ? scheduledDay : nil,
                                  kind: trackingKind, target: targetValue, manuallyComplete: isCompleted,
                                  facts: facts)
    }

    func dailyProgress(on date: Date, with facts: [SessionFact]) -> ActionProgress {
        guard trackingKind == .duration, let target = scope == .today ? targetValue : dailyTargetMinutes else {
            return progress(with: facts)
        }
        return LedgerStatistics.progress(id: id, weekKey: weekKey, day: date, kind: .duration,
                                         target: target, manuallyComplete: scope == .today && isCompleted, facts: facts)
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
    private struct TemplateWeek: Hashable {
        let templateID: UUID
        let weekKey: String
    }

    /// Statistical slices are transient. History, editing and calendar sync keep the original row.
    static func facts(for sessions: [StudySession], actions: [ActionItem], weeks: WeekCalculator = .init()) -> [SessionFact] {
        let byID = Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0) })
        var byTemplateWeek: [TemplateWeek: ActionItem] = [:]
        for action in actions where action.trackingKind == .duration {
            guard let template = action.weeklyTemplateId else { continue }
            let key = TemplateWeek(templateID: template, weekKey: action.weekKey)
            if let prior = byTemplateWeek[key], !prior.isArchived || action.isArchived { continue }
            byTemplateWeek[key] = action
        }

        return sessions.flatMap { session -> [SessionFact] in
            func fact(at date: Date, week: String, seconds: Int, count: Int, actionID: UUID?, title: String) -> SessionFact {
                SessionFact(startedAt: date, weekKey: week, durationSeconds: seconds, countDelta: count,
                            categoryName: session.categoryName, colorToken: session.colorToken, actionItemId: actionID,
                            sessionID: session.id, title: title)
            }
            let original = fact(at: session.startedAt, week: session.weekKey, seconds: session.durationSeconds,
                                count: session.countDelta, actionID: session.actionItemId, title: session.title)
            guard session.importedEntryId == nil, session.durationSeconds > 0, session.startedAt < session.endedAt else {
                return [original]
            }

            let firstDay = weeks.calendar.startOfDay(for: session.startedAt)
            if let day = weeks.calendar.dateInterval(of: .day, for: session.startedAt), session.endedAt <= day.end {
                return [fact(at: session.startedAt, week: weeks.key(for: firstDay), seconds: session.durationSeconds,
                             count: session.countDelta, actionID: session.actionItemId, title: session.title)]
            }

            let shares = LedgerStatistics.dailyShares(seconds: session.durationSeconds, start: session.startedAt,
                                                      end: session.endedAt, segments: session.focusSegments, weeks: weeks)
            guard !shares.isEmpty else { return [original] }
            let origin = session.actionItemId.flatMap { byID[$0] }
            let originalWeek = origin?.weekKey ?? session.weekKey
            var slices = shares.map { share in
                let week = weeks.key(for: share.day)
                let mapped = week == originalWeek ? nil : origin?.weeklyTemplateId.flatMap {
                    byTemplateWeek[TemplateWeek(templateID: $0, weekKey: week)]
                }
                return fact(at: share.day, week: week, seconds: share.seconds,
                            count: share.day == firstDay ? session.countDelta : 0,
                            actionID: week == originalWeek ? session.actionItemId : mapped?.id,
                            title: mapped?.title ?? session.title)
            }
            if session.countDelta > 0 && !shares.contains(where: { $0.day == firstDay }) {
                slices.insert(fact(at: session.startedAt, week: session.weekKey, seconds: 0,
                                   count: session.countDelta, actionID: session.actionItemId, title: session.title), at: 0)
            }
            return slices
        }
    }

    struct TaskRecord: Identifiable {
        let session: StudySession
        let crossWeekSeconds: Int?
        var id: UUID { session.id }
    }

    static func taskRecords(for item: ActionItem, sessions: [StudySession], facts: [SessionFact]) -> [TaskRecord] {
        var contributed: [UUID: Int] = [:]
        for fact in facts where fact.actionItemId == item.id && fact.weekKey == item.weekKey {
            guard let id = fact.sessionID else { continue }
            contributed[id, default: 0] += fact.durationSeconds
        }
        return sessions.compactMap { session in
            let native = session.actionItemId == item.id && session.weekKey == item.weekKey
            let seconds = contributed[session.id]
            guard native || seconds != nil else { return nil }
            return TaskRecord(session: session, crossWeekSeconds: session.weekKey == item.weekKey ? nil : seconds)
        }
    }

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
