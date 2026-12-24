import ActivityKit
import Foundation
import Observation
import OSLog

@MainActor @Observable
final class LiveActivityService {
    static let shared = LiveActivityService()
    private let logger = Logger(subsystem: "com.hanshanyu123.daymark", category: "LiveActivity")
    private var pendingTask: Task<Void, Never>?

    func sync(snapshot: ActiveTimerSnapshot?, enabled: Bool, confirmingSave: Bool = false) {
        let previous = pendingTask
        let payload = snapshot
        pendingTask = Task {
            await previous?.value
            await performSync(snapshot: payload, enabled: enabled, confirmingSave: confirmingSave)
        }
    }

    func waitForSync() async {
        await pendingTask?.value
    }

    func endExpired(sessionID: UUID) async {
        let previous = pendingTask
        let task = Task {
            await previous?.value
            for activity in Activity<StudyTimerAttributes>.activities where activity.attributes.sessionID == sessionID {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        pendingTask = task
        await task.value
    }

    private func performSync(snapshot: ActiveTimerSnapshot?, enabled: Bool, confirmingSave: Bool) async {
        let activities = Activity<StudyTimerAttributes>.activities
        guard enabled, let snapshot else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        let now = Date.now
        let elapsed = max(0, Int(snapshot.elapsed(at: now)))
        let timerStartDate = (snapshot.runningSince ?? snapshot.recordEndedAt ?? snapshot.startedAt)
            .addingTimeInterval(-snapshot.accumulatedSeconds)
        let state = StudyTimerAttributes.ContentState(
            isPaused: snapshot.isPaused,
            timerStartDate: timerStartDate,
            accumulatedSeconds: snapshot.isPaused ? elapsed : Int(snapshot.accumulatedSeconds),
            title: snapshot.title,
            subject: Self.defaultSubject(for: snapshot),
            confirmingSave: confirmingSave
        )
        let content = ActivityContent(state: state, staleDate: nil)

        if let matching = activities.first(where: { $0.attributes.sessionID == snapshot.id }) {
            for extra in activities where extra.id != matching.id {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            if matching.content.state != state { await matching.update(content) }
            return
        }

        for existing in activities {
            await existing.end(nil, dismissalPolicy: .immediate)
        }
        let attributes = StudyTimerAttributes(sessionID: snapshot.id)
        do {
            _ = try Activity<StudyTimerAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
        } catch {
            logger.error("Live Activity request failed (code \((error as NSError).code, privacy: .public))")
        }
    }

    static func defaultSubject(for snapshot: ActiveTimerSnapshot?) -> String {
        guard let snapshot else { return "" }
        let trimmed = snapshot.categoryName.ledgerTrimmed
        guard !trimmed.isEmpty,
              trimmed != snapshot.title.ledgerTrimmed,
              LedgerCategory(rawValue: trimmed) == nil else {
            return ""
        }
        return trimmed
    }
}
