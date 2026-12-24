import EventKit
import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class CalendarSyncService {
    private let store = EKEventStore()
    private let defaults = UserDefaults.standard

    private(set) var authorization = EKEventStore.authorizationStatus(for: .event)
    private(set) var calendars: [EKCalendar] = []
    var planCalendarId: String {
        didSet { defaults.set(planCalendarId, forKey: "calendar.plan") }
    }
    var recordsCalendarId: String {
        didSet { defaults.set(recordsCalendarId, forKey: "calendar.records") }
    }
    var fitnessCalendarId: String {
        didSet { defaults.set(fitnessCalendarId, forKey: "studyledger.calendar.fitness") }
    }
    var autoPlan: Bool {
        didSet { defaults.set(autoPlan, forKey: "calendar.autoPlan") }
    }
    var autoRecords: Bool {
        didSet { defaults.set(autoRecords, forKey: "calendar.autoRecords") }
    }
    var hasAccess: Bool { authorization == .fullAccess }

    init() {
        planCalendarId = defaults.string(forKey: "calendar.plan") ?? ""
        recordsCalendarId = defaults.string(forKey: "calendar.records") ?? ""
        fitnessCalendarId = defaults.string(forKey: "studyledger.calendar.fitness") ?? ""
        autoPlan = defaults.object(forKey: "calendar.autoPlan") as? Bool ?? true
        autoRecords = defaults.object(forKey: "calendar.autoRecords") as? Bool ?? true
        refresh()
    }

    func refresh() {
        authorization = EKEventStore.authorizationStatus(for: .event)
        calendars = hasAccess ? store.calendars(for: .event).filter(\.allowsContentModifications)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : []
    }

    func requestAccess() async throws {
        defer { refresh() }
        _ = try await store.requestFullAccessToEvents()
    }

    func createCalendar(for destination: CalendarDestination) throws {
        refresh()
        guard hasAccess else { throw SyncError.accessRequired }
        let sources = store.sources
        let source = sources.first { $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("iCloud") }
            ?? sources.first { $0.sourceType == .local }
            ?? store.defaultCalendarForNewEvents?.source
        guard let source else { throw SyncError.noCalendar }
        let existing = calendars.first {
            $0.title == destination.calendarName && $0.source.sourceIdentifier == source.sourceIdentifier
        }
        let target: EKCalendar
        if let existing {
            target = existing
        } else {
            target = EKCalendar(for: .event, eventStore: store)
            target.title = destination.calendarName
            target.source = source
            try store.saveCalendar(target, commit: true)
        }
        if destination == .plan { planCalendarId = target.calendarIdentifier }
        else { recordsCalendarId = target.calendarIdentifier }
        refresh()
    }

    func markPlanChange(_ item: ActionItem, in context: ModelContext) {
        if !item.hasSchedule {
            queueDeletion(of: item, in: context)
            item.calendarEventIdentifier = nil
            item.calendarLookupStart = nil
            item.calendarSyncStatusRaw = CalendarSyncStatus.none.rawValue
        } else if autoPlan {
            item.calendarSyncStatusRaw = CalendarSyncStatus.pending.rawValue
        } else if item.calendarSyncStatusRaw == CalendarSyncStatus.pending.rawValue {
            item.calendarSyncStatusRaw = item.calendarEventIdentifier == nil
                ? CalendarSyncStatus.none.rawValue : CalendarSyncStatus.synced.rawValue
        }
    }

    func queueDeletion(of item: ActionItem, in context: ModelContext) {
        LedgerStore.queueCalendarDeletion(id: item.id, identifier: item.calendarEventIdentifier, lookup: item.calendarLookupStart, in: context)
    }

    func queueDeletion(of session: StudySession, in context: ModelContext) {
        SessionCalendarSync.queueDeletion(of: session, in: context)
    }

    func pushPending(in context: ModelContext, includeFailed: Bool = false) {
        refresh()
        guard hasAccess else { return }
        flushDeletions(in: context)
        let retryable: Set<String> = includeFailed ? ["pending", "failed"] : ["pending"]
        do {
            let actions = try context.fetch(FetchDescriptor<ActionItem>())
            for item in actions where item.hasSchedule && retryable.contains(item.calendarSyncStatusRaw) {
                guard let start = item.scheduledStart, let end = item.scheduledEnd else { continue }
                let input = ICSExporter.Event(id: item.id, title: item.title, notes: item.notes,
                                              start: start, end: end, allDay: item.isAllDay)
                push(input, to: .plan, identifier: item.calendarEventIdentifier, lookup: item.calendarLookupStart,
                     in: context, prepare: { item.calendarLookupStart = $0 }) { identifier, status in
                    item.calendarEventIdentifier = identifier
                    item.calendarSyncStatusRaw = status.rawValue
                }
            }
            let outstanding = Set(try context.fetch(FetchDescriptor<PendingCalendarDeletion>()).map(\.ownerId))
            let sessions = try context.fetch(FetchDescriptor<StudySession>())
            for session in sessions where retryable.contains(session.calendarSyncStatusRaw) {
                if session.calendarExports.contains(where: { outstanding.contains($0.id) }) { continue }
                do {
                    let target = try selectedCalendar(for: session)
                    try SessionCalendarSync.reconcile(session, in: context) { input, identifier, lookup in
                        let existing = find(id: input.id, identifier: identifier, near: lookup)
                            ?? find(id: input.id, identifier: nil, near: input.start)
                        return try saveEvent(input, in: target, existing: existing)
                    }
                } catch {
                    session.calendarSyncStatusRaw = "failed"
                    try LedgerStore.save(context)
                }
            }
            flushDeletions(in: context)
        } catch {
            context.rollback()
        }
    }

    private func push(_ input: ICSExporter.Event, to destination: CalendarDestination, identifier: String?,
                      lookup: Date?, in context: ModelContext, prepare: (Date) -> Void,
                      finish: (String?, CalendarSyncStatus) -> Void) {
        do {
            let target = try selectedCalendar(for: destination)
            let existing = find(id: input.id, identifier: identifier, near: lookup)
            // Preserve the old identity for updates. For a new event, save its search anchor
            // before committing to EventKit, in case the process stops between the two writes.
            if let existing, let existingIdentifier = existing.eventIdentifier {
                finish(existingIdentifier, .pending)
            } else {
                prepare(input.start)
            }
            try context.save()
            let identifier = try saveEvent(input, in: target, existing: existing)
            prepare(input.start)
            finish(identifier, .synced)
            try context.save()
        } catch {
            context.rollback()
            finish(identifier, .failed)
            do { try context.save() } catch { context.rollback() }
        }
    }

    private func saveEvent(_ input: ICSExporter.Event, in target: EKCalendar, existing: EKEvent?) throws -> String {
        let event = existing ?? EKEvent(eventStore: store)
        event.calendar = target
        event.title = input.title
        event.notes = input.notes
        event.url = marker(for: input.id)
        event.isAllDay = input.allDay
        event.startDate = input.start
        event.endDate = input.end
        try store.save(event, span: .thisEvent, commit: true)
        guard let identifier = event.eventIdentifier else { throw SyncError.missingIdentifier }
        return identifier
    }

    private func flushDeletions(in context: ModelContext) {
        guard let deletions = try? context.fetch(FetchDescriptor<PendingCalendarDeletion>()) else { return }
        for deletion in deletions {
            do {
                if let event = find(id: deletion.ownerId, identifier: deletion.identifier, near: deletion.lookupStart) {
                    try store.remove(event, span: .thisEvent, commit: true)
                }
                context.delete(deletion)
                try context.save()
            } catch {
                context.rollback()
            }
        }
    }

    private func selectedCalendar(for session: StudySession) throws -> EKCalendar {
        if session.isFitnessRecord, !fitnessCalendarId.isEmpty {
            if let target = calendars.first(where: { $0.calendarIdentifier == fitnessCalendarId }) {
                return target
            }
            throw SyncError.noCalendar
        }
        return try selectedCalendar(for: .records)
    }

    private func selectedCalendar(for destination: CalendarDestination) throws -> EKCalendar {
        let id = destination == .plan ? planCalendarId : recordsCalendarId
        if id.isEmpty, let target = store.defaultCalendarForNewEvents, target.allowsContentModifications {
            return target
        }
        if !id.isEmpty, let target = calendars.first(where: { $0.calendarIdentifier == id }) {
            return target
        }
        throw SyncError.noCalendar
    }

    private func marker(for id: UUID) -> URL {
        URL(string: "studyledger://entry/\(id.uuidString)")!
    }

    private func find(id: UUID, identifier: String?, near date: Date?) -> EKEvent? {
        let url = marker(for: id)
        if let identifier, let event = store.event(withIdentifier: identifier), event.url == url { return event }
        guard let date else { return nil }
        let margin: TimeInterval = 3 * 86_400
        let predicate = store.predicateForEvents(withStart: date.addingTimeInterval(-margin),
                                                 end: date.addingTimeInterval(margin), calendars: nil)
        return store.events(matching: predicate).first { $0.url == url }
    }

    private enum SyncError: LocalizedError {
        case accessRequired, noCalendar, missingIdentifier
        var errorDescription: String? {
            switch self {
            case .accessRequired: return "请先授予完整日历访问权限。"
            case .noCalendar: return "没有可写的目标日历，请在设置中选择日历。"
            case .missingIdentifier: return "日历没有返回事件标识，请重试同步。"
            }
        }
    }
}
