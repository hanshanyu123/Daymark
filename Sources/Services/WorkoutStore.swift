import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class WorkoutStore {
    struct Draft: Codable, Identifiable {
        let id: UUID
        let actionID: UUID
        let templateID: UUID?
        let title: String
        let category: String
        let color: String
        let start: Date
    }

    private let defaults: UserDefaults
    private let key = "studyledger.activeWorkout"
    private(set) var active: Draft?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        active = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
    }

    func start(_ action: ActionItem, at date: Date = .now) throws {
        guard active == nil, action.trackingKind == .count, !action.isArchived else { return }
        let draft = Draft(id: UUID(), actionID: action.id, templateID: action.weeklyTemplateId,
                          title: action.title, category: action.categoryName,
                          color: action.colorToken, start: date)
        defaults.set(try JSONEncoder().encode(draft), forKey: key)
        active = draft
    }

    func runningWorkout(for actionID: UUID) -> Draft? {
        active.flatMap { $0.actionID == actionID ? $0 : nil }
    }

    func discard(_ id: UUID) {
        guard active?.id == id else { return }
        defaults.removeObject(forKey: key)
        active = nil
    }

    func save(_ draft: Draft, start: Date, end: Date, note: String, sync: Bool,
              in context: ModelContext, weeks: WeekCalculator = .init()) throws {
        guard active?.id == draft.id, end > start, end <= .now else {
            throw WorkoutError.invalid
        }
        let id = draft.id
        if try context.fetchCount(FetchDescriptor<StudySession>(predicate: #Predicate { $0.id == id })) == 0 {
            let week = weeks.key(for: start)
            let actions = try context.fetch(FetchDescriptor<ActionItem>())
            let eligible = actions.filter { DailyCheckInStore.canCheckIn($0, on: start, weeks: weeks) }
            let action = eligible.first { $0.id == draft.actionID }
                ?? draft.templateID.flatMap { id in eligible.first { $0.weeklyTemplateId == id } }
            let counted: Bool
            if let action {
                counted = try !DailyCheckInStore.hasCheckIn(for: action.id, on: start, in: context, weeks: weeks)
            } else {
                counted = false
            }
            let session = StudySession(id: id, title: draft.title, summary: note.ledgerTrimmed,
                                       categoryName: draft.category, colorToken: draft.color,
                                       startedAt: start, endedAt: end, durationSeconds: 0,
                                       countDelta: counted ? 1 : 0, source: .workout,
                                       actionItemId: action?.id, goalId: action?.goal?.id)
            session.weekKey = week
            session.calendarSyncStatusRaw = sync ? "pending" : "none"
            context.insert(session)
            try LedgerStore.save(context)
        }
        discard(id)
    }

    private enum WorkoutError: LocalizedError {
        case invalid
        var errorDescription: String? { "请选择有效的训练起止时间，或重新打开当前训练。" }
    }
}
