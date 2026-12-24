import Foundation

enum ActionCompletionKind: Equatable {
    case taskGoal
    case fitnessDaily
    case fitnessWeekly
}

enum CompletionFeedbackEvent: Equatable {
    case none
    case singleTask(ActionCompletionKind)
    case allTodayComplete
}

final class DailyCelebrationStore {
    nonisolated static let storageKey = "studyledger.allTodayCelebratedDay"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func dayKey(for date: Date, calendar: Calendar = WeekCalculator().calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func hasCelebrated(on date: Date, calendar: Calendar = WeekCalculator().calendar) -> Bool {
        defaults.string(forKey: Self.storageKey) == Self.dayKey(for: date, calendar: calendar)
    }

    func markCelebrated(on date: Date, calendar: Calendar = WeekCalculator().calendar) {
        defaults.set(Self.dayKey(for: date, calendar: calendar), forKey: Self.storageKey)
    }
}

enum MilestoneFeedbackEvaluator {
    static func countsTowardToday(_ item: ActionItem, on date: Date, weeks: WeekCalculator = .init()) -> Bool {
        guard !item.isArchived, item.weekKey == weeks.key(for: date) else { return false }
        if item.isScheduled(on: date, weeks: weeks) { return true }
        guard item.scope == .week else { return false }
        return item.trackingKind == .duration && (item.dailyTargetMinutes ?? 0) > 0
    }

    static func evaluateCompletion(
        wasTaskComplete: Bool,
        isTaskComplete: Bool,
        taskKind: TrackingKind,
        wasWeeklyComplete: Bool = false,
        isWeeklyComplete: Bool = false,
        wasAllTodayComplete: Bool,
        isAllTodayComplete: Bool,
        todayTotal: Int,
        isHistoricalBackfill: Bool = false,
        feedbackEnabled: Bool,
        date: Date = .now,
        celebrationStore: DailyCelebrationStore,
        calendar: Calendar = WeekCalculator().calendar
    ) -> CompletionFeedbackEvent {
        guard feedbackEnabled, !isHistoricalBackfill else { return .none }

        if todayTotal > 0, !wasAllTodayComplete, isAllTodayComplete {
            if !celebrationStore.hasCelebrated(on: date, calendar: calendar) {
                celebrationStore.markCelebrated(on: date, calendar: calendar)
                return .allTodayComplete
            }
            return .none
        }

        if taskKind == .count {
            if !wasWeeklyComplete && isWeeklyComplete {
                return .singleTask(.fitnessWeekly)
            }
            if !wasTaskComplete && isTaskComplete {
                return .singleTask(.fitnessDaily)
            }
            return .none
        }

        if !wasTaskComplete && isTaskComplete {
            return .singleTask(.taskGoal)
        }
        return .none
    }
}
