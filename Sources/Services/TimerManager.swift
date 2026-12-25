import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class TimerManager {
    static let shared = TimerManager(synchronizeActivity: true)

    struct SaveConfirmation: Identifiable {
        let snapshot: ActiveTimerSnapshot
        let version: UInt64
        var id: UUID { snapshot.id }
    }

    enum ExternalPauseResult: Equatable { case applied, unchanged, confirmingSave, expired }
    enum SubjectChange: Equatable { case unchanged, renamed, confirmSplit }

    private let synchronizeActivity: Bool
    private let defaults: UserDefaults
    private let storage: TimerSnapshotStorage
    private(set) var snapshot: ActiveTimerSnapshot?
    private(set) var pendingSaveSnapshotID: UUID?
    private var version: UInt64 = 0

    init(defaults: UserDefaults = .standard, synchronizeActivity: Bool = false) {
        self.synchronizeActivity = synchronizeActivity
        self.defaults = defaults
        storage = TimerSnapshotStorage(defaults: defaults)
        snapshot = storage.load()
    }

    enum Opening: Equatable {
        case standby, current, occupied(String)
    }

    func opening(for action: ActionItem?) -> Opening {
        guard let snapshot else { return .standby }
        return snapshot.linkedActionItemId == action?.id ? .current : .occupied(snapshot.title)
    }

    func start(action: ActionItem?, title: String = "", subject: String? = nil, draftNote: String = "",
               backdate: FocusStart? = nil, at date: Date = .now) {
        let start = backdate?.date ?? date
        guard snapshot == nil, start <= date, date.timeIntervalSince(start) <= 6 * 3600 else { return }
        let name = title.ledgerTrimmed
        let subjectName = subject?.ledgerTrimmed ?? ""
        let resolvedCategory = subjectName.isEmpty ? (action?.categoryName ?? "") : subjectName
        update(ActiveTimerSnapshot(startedAt: start, runningSince: start,
                                   title: action?.title ?? (name.isEmpty ? ActiveTimerSnapshot.defaultTitle : name),
                                   linkedActionItemId: action?.id, linkedGoalId: action?.goal?.id,
                                   categoryName: resolvedCategory, colorToken: action?.colorToken ?? "blue", draftNote: draftNote,
                                   freeTimerTarget: action == nil ? defaultFreeTimerTarget : nil))
    }

    func updateDraft(title: String? = nil, subject: String? = nil, note: String? = nil) {
        guard pendingSaveSnapshotID == nil, var value = snapshot else { return }
        if let title, value.linkedActionItemId == nil {
            let name = title.ledgerTrimmed
            value.title = name.isEmpty ? ActiveTimerSnapshot.defaultTitle : name
        }
        if let subject {
            value.categoryName = subject.ledgerTrimmed
        }
        if let note { value.draftNote = note }
        guard value != snapshot else { return }
        update(value)
    }

    func togglePause(at date: Date = .now) {
        guard let snapshot else { return }
        _ = setPaused(!snapshot.isPaused, sessionID: snapshot.id, at: date)
    }

    private func setPaused(_ paused: Bool, sessionID: UUID, at date: Date) -> ExternalPauseResult {
        guard var value = snapshot, value.id == sessionID else { return .expired }
        guard pendingSaveSnapshotID == nil else { return .confirmingSave }
        guard value.isPaused != paused else { return .unchanged }
        if paused {
            value.pause(at: date)
            value.recordEndedAt = date
        } else {
            value.resume(at: date)
        }
        update(value)
        return .applied
    }

    func handleExternalPause(_ paused: Bool, sessionID: UUID, at date: Date = .now,
                             awaitSync: @MainActor () async -> Void,
                             endExpired: @MainActor (UUID) async -> Void) async -> ExternalPauseResult {
        let result = setPaused(paused, sessionID: sessionID, at: date)
        if result == .expired {
            await endExpired(sessionID)
        } else {
            if result != .applied { syncActivity() }
            await awaitSync()
        }
        return result
    }

    func beginSave(at date: Date = .now) -> SaveConfirmation? {
        guard pendingSaveSnapshotID == nil, let snapshot, snapshot.elapsed(at: date) >= 1 else { return nil }
        pendingSaveSnapshotID = snapshot.id
        guard let finished = finish(at: date) else { return nil }
        return SaveConfirmation(snapshot: finished, version: version)
    }

    func canSave(_ confirmation: SaveConfirmation) -> Bool {
        pendingSaveSnapshotID == confirmation.id && snapshot?.id == confirmation.id && snapshot?.isPaused == true
            && version == confirmation.version
    }

    func cancelSave(_ confirmation: SaveConfirmation) {
        guard canSave(confirmation) else { return }
        pendingSaveSnapshotID = nil
        version &+= 1
        syncActivity()
    }

    func completeSave(_ confirmation: SaveConfirmation) {
        guard canSave(confirmation) else { return }
        clear()
    }

    func changeSubject(to subject: String, at date: Date = .now) -> SubjectChange {
        guard pendingSaveSnapshotID == nil, let snapshot, snapshot.categoryName != subject else { return .unchanged }
        if snapshot.elapsed(at: date) >= 60 { return .confirmSplit }
        updateDraft(subject: subject)
        return .renamed
    }

    private var defaultFreeTimerTarget: String {
        defaults.string(forKey: FocusPreferences.defaultFreeTimerTargetKey) ?? ""
    }

    func attributedAction(for snapshot: ActiveTimerSnapshot?, at date: Date = .now,
                          in actions: [ActionItem], weeks: WeekCalculator = .init()) -> ActionItem? {
        if let snapshot {
            return DefaultTaskLinker.timerAction(for: snapshot, in: actions,
                                                preferredTarget: snapshot.freeTimerTarget ?? defaultFreeTimerTarget,
                                                weeks: weeks)
        }
        return DefaultTaskLinker.defaultStudyAction(for: date, in: actions, preferredTarget: defaultFreeTimerTarget, weeks: weeks)
    }

    func splitSubject(to subject: String, sessionID: UUID, at date: Date = .now, sync: Bool,
                      splitThresholdMinutes: Int, in context: ModelContext, weeks: WeekCalculator = .init()) throws -> Bool {
        guard pendingSaveSnapshotID == nil, var previous = snapshot, previous.id == sessionID,
              previous.categoryName != subject, previous.elapsed(at: date) >= 60 else { return false }
        let wasRunning = !previous.isPaused
        let end = previous.recordEndedAt ?? date
        previous.pause(at: date)
        let actions = try context.fetch(FetchDescriptor<ActionItem>())
        let action = attributedAction(for: previous, in: actions, weeks: weeks)
        let category = previous.categoryName.isEmpty ? (action?.categoryName ?? "") : previous.categoryName
        let record = StudySession(id: previous.id, title: action?.title ?? previous.title,
                                  summary: previous.resolvedNote(previous.draftNote, assignedToTask: action != nil),
                                  categoryName: category, colorToken: action?.colorToken ?? previous.colorToken,
                                  startedAt: previous.startedAt, endedAt: end,
                                  durationSeconds: Int(previous.accumulatedSeconds), source: .timer,
                                  actionItemId: action?.id, goalId: action?.goal?.id)
        record.weekKey = weeks.key(for: previous.startedAt)
        try record.storeRawSegments(previous.segments, splitThresholdMinutes: splitThresholdMinutes)
        record.calendarSyncStatusRaw = sync ? "pending" : "none"
        context.insert(record)
        try LedgerStore.save(context)
        update(ActiveTimerSnapshot(startedAt: date, runningSince: wasRunning ? date : nil,
                                   title: previous.title, linkedActionItemId: previous.linkedActionItemId,
                                   linkedGoalId: previous.linkedGoalId, categoryName: subject, colorToken: previous.colorToken,
                                   freeTimerTarget: previous.linkedActionItemId == nil ? previous.freeTimerTarget ?? defaultFreeTimerTarget : nil))
        return true
    }

    func finish(at date: Date = .now) -> ActiveTimerSnapshot? {
        guard var value = snapshot, value.elapsed(at: date) >= 1 else { return nil }
        let end = value.recordEndedAt ?? date
        value.pause(at: date)
        value.recordEndedAt = max(end, value.startedAt.addingTimeInterval(1))
        update(value)
        return value
    }

    func clear() {
        pendingSaveSnapshotID = nil
        update(nil)
    }

    func syncActivity() {
        guard synchronizeActivity else { return }
        LiveActivityService.shared.sync(snapshot: snapshot,
                                        enabled: defaults.object(forKey: FocusPreferences.liveActivityEnabledKey) as? Bool ?? true,
                                        confirmingSave: pendingSaveSnapshotID != nil)
    }

    private func update(_ value: ActiveTimerSnapshot?) {
        let previous = snapshot
        version &+= 1
        snapshot = value
        storage.save(value)
        if previous?.id != value?.id || previous?.isPaused != value?.isPaused ||
            previous?.title != value?.title || previous?.categoryName != value?.categoryName || pendingSaveSnapshotID != nil {
            syncActivity()
        }
    }
}
