import XCTest
@testable import StudyLedger

@MainActor
final class V008FeatureTests: XCTestCase {
    private let day1 = Date(timeIntervalSince1970: 1_800_000_000)

    func testGoalCompletionFeedbackPreferenceDefaultsTrueAndPersists() throws {
        let suite = "StudyLedgerTests.V008Prefs.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let prefs = FocusPreferences(defaults: defaults)
        XCTAssertTrue(prefs.goalCompletionFeedback)

        prefs.goalCompletionFeedback = false
        let reloaded = FocusPreferences(defaults: defaults)
        XCTAssertFalse(reloaded.goalCompletionFeedback)
    }

    func testMilestoneEvaluatorSingleTaskAndFitnessDistinction() throws {
        let suite = "StudyLedgerTests.V008Single.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DailyCelebrationStore(defaults: defaults)
        let cal = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))).calendar

        // Duration / check incomplete -> complete fires .singleTask(.taskGoal)
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: false, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: store, calendar: cal
            ),
            .singleTask(.taskGoal)
        )

        // Re-edit of already complete task fires .none
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: true, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: false, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: store, calendar: cal
            ),
            .none
        )

        // Fitness daily check-in (1/3) vs weekly completion (3/3)
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .count,
                wasWeeklyComplete: false, isWeeklyComplete: false,
                wasAllTodayComplete: false, isAllTodayComplete: false, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: store, calendar: cal
            ),
            .singleTask(.fitnessDaily)
        )
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .count,
                wasWeeklyComplete: false, isWeeklyComplete: true,
                wasAllTodayComplete: false, isAllTodayComplete: false, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: store, calendar: cal
            ),
            .singleTask(.fitnessWeekly)
        )

        // Historical backfill and disabled setting never fire
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: true, todayTotal: 3,
                isHistoricalBackfill: true, feedbackEnabled: true, date: day1,
                celebrationStore: store, calendar: cal
            ),
            .none
        )
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: true, todayTotal: 3,
                feedbackEnabled: false, date: day1, celebrationStore: store, calendar: cal
            ),
            .none
        )
    }

    func testAllTodayCompleteEscalatesOncePerDayAndResetsNextDay() throws {
        let suite = "StudyLedgerTests.V008AllToday.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DailyCelebrationStore(defaults: defaults)
        let cal = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))).calendar

        // Completing the final item escalates to .allTodayComplete (suppressing single-task double haptic)
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .count,
                wasWeeklyComplete: false, isWeeklyComplete: true,
                wasAllTodayComplete: false, isAllTodayComplete: true, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: store, calendar: cal
            ),
            .allTodayComplete
        )
        XCTAssertTrue(store.hasCelebrated(on: day1, calendar: cal))

        // Relaunch / toggling again on the same day does NOT re-celebrate
        let reloadedStore = DailyCelebrationStore(defaults: defaults)
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: true, todayTotal: 3,
                feedbackEnabled: true, date: day1, celebrationStore: reloadedStore, calendar: cal
            ),
            .none
        )

        // Next day can celebrate fresh
        let day2 = day1.addingTimeInterval(86_400)
        XCTAssertFalse(reloadedStore.hasCelebrated(on: day2, calendar: cal))
        XCTAssertEqual(
            MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: false, isTaskComplete: true, taskKind: .duration,
                wasAllTodayComplete: false, isAllTodayComplete: true, todayTotal: 3,
                feedbackEnabled: true, date: day2, celebrationStore: reloadedStore, calendar: cal
            ),
            .allTodayComplete
        )
    }

    func testBrandRenameToXueqiPreservesCalendarNames() {
        XCTAssertEqual(CalendarDestination.plan.calendarName, "Daymark · 计划")
        XCTAssertEqual(CalendarDestination.records.calendarName, "Daymark · 记录")
    }
}
