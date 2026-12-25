import Foundation
import Observation

@MainActor @Observable
final class FocusPreferences {
    nonisolated static let hideSecondsKey = "studyledger.hideSeconds"
    nonisolated static let liveActivityEnabledKey = "studyledger.liveActivityEnabled"
    nonisolated static let calendarSplitThresholdMinutesKey = "studyledger.calendarSplitThresholdMinutes"
    nonisolated static let defaultFreeTimerTargetKey = "studyledger.defaultFreeTimerTarget"
    nonisolated static let goalCompletionFeedbackKey = "studyledger.goalCompletionFeedback"
    nonisolated static let allowedCalendarSplitThresholds = [0, 5, 10, 15]
    nonisolated static let noAutoAttributionToken = "__none__"

    private let defaults: UserDefaults

    var hideSeconds: Bool {
        didSet { defaults.set(hideSeconds, forKey: Self.hideSecondsKey) }
    }

    var liveActivityEnabled: Bool {
        didSet { defaults.set(liveActivityEnabled, forKey: Self.liveActivityEnabledKey) }
    }

    var calendarSplitThresholdMinutes: Int {
        didSet { defaults.set(calendarSplitThresholdMinutes, forKey: Self.calendarSplitThresholdMinutesKey) }
    }

    var defaultFreeTimerTarget: String {
        didSet { defaults.set(defaultFreeTimerTarget, forKey: Self.defaultFreeTimerTargetKey) }
    }

    var goalCompletionFeedback: Bool {
        didSet { defaults.set(goalCompletionFeedback, forKey: Self.goalCompletionFeedbackKey) }
    }

    var calendarSplitThresholdSeconds: TimeInterval {
        Self.splitThresholdSeconds(forMinutes: calendarSplitThresholdMinutes)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hideSeconds = defaults.bool(forKey: Self.hideSecondsKey)
        liveActivityEnabled = defaults.object(forKey: Self.liveActivityEnabledKey) as? Bool ?? true
        calendarSplitThresholdMinutes = Self.readCalendarSplitThresholdMinutes(from: defaults)
        defaultFreeTimerTarget = defaults.string(forKey: Self.defaultFreeTimerTargetKey) ?? ""
        goalCompletionFeedback = defaults.object(forKey: Self.goalCompletionFeedbackKey) as? Bool ?? true
    }

    func reload() {
        let restored = FocusPreferences(defaults: defaults)
        hideSeconds = restored.hideSeconds
        liveActivityEnabled = restored.liveActivityEnabled
        calendarSplitThresholdMinutes = restored.calendarSplitThresholdMinutes
        defaultFreeTimerTarget = restored.defaultFreeTimerTarget
        goalCompletionFeedback = restored.goalCompletionFeedback
    }

    static func readCalendarSplitThresholdMinutes(from defaults: UserDefaults = .standard) -> Int {
        guard defaults.object(forKey: calendarSplitThresholdMinutesKey) != nil else { return 5 }
        let raw = defaults.integer(forKey: calendarSplitThresholdMinutesKey)
        return allowedCalendarSplitThresholds.contains(raw) ? raw : 5
    }

    static func splitThresholdSeconds(forMinutes minutes: Int) -> TimeInterval {
        minutes <= 0 ? .infinity : TimeInterval(minutes * 60)
    }
}
