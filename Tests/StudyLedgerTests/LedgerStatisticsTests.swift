import XCTest
@testable import StudyLedger

final class LedgerStatisticsTests: XCTestCase {
    private func fact(_ day: Date, week: String, seconds: Int, count: Int = 0,
                      category: String = "英语", action: UUID? = nil) -> SessionFact {
        SessionFact(startedAt: day, weekKey: week, durationSeconds: seconds, countDelta: count,
                    categoryName: category, colorToken: "blue", actionItemId: action)
    }

    func testProgressFiltersByWeekDayAndAction() {
        let weeks = WeekCalculator()
        let now = weeks.calendar.startOfDay(for: .now)
        let key = weeks.key(for: now)
        let action = UUID()
        let facts = [fact(now, week: key, seconds: 90, action: action),
                     fact(now, week: key, seconds: 900, action: UUID()),
                     fact(now, week: "2025-W01", seconds: 3000, action: action),
                     fact(weeks.day(now, shiftedBy: 1), week: key, seconds: 60, action: action)]
        let today = LedgerStatistics.progress(id: action, weekKey: key, day: now, kind: .duration,
                                              target: 2, manuallyComplete: false, facts: facts)
        let week = LedgerStatistics.progress(id: action, weekKey: key, day: nil, kind: .duration,
                                             target: 2, manuallyComplete: false, facts: facts)
        XCTAssertEqual(today.value, 90)
        XCTAssertEqual(today.fraction, 0.75)
        XCTAssertFalse(today.complete)
        XCTAssertEqual(week.value, 150)
        XCTAssertTrue(week.complete)
    }

    func testCountsAndManualChecksDoNotContributeStudyTime() {
        let now = Date.now
        let id = UUID()
        let facts = [fact(now, week: "2026-W51", seconds: 0, count: 1, action: id),
                     fact(now, week: "2026-W51", seconds: 300, action: id)]
        let count = LedgerStatistics.progress(id: id, weekKey: "2026-W51", day: nil, kind: .count,
                                              target: 2, manuallyComplete: false, facts: facts)
        let check = LedgerStatistics.progress(id: UUID(), weekKey: "2026-W51", day: nil, kind: .check,
                                              target: 1, manuallyComplete: true, facts: facts)
        XCTAssertEqual(count.value, 1)
        XCTAssertFalse(count.complete)
        XCTAssertTrue(check.complete)
        XCTAssertEqual(LedgerStatistics.categories(facts).first?.seconds, 300)
    }

    func testStreakStartsYesterdayAndDailyAggregationFillsGaps() {
        let weeks = WeekCalculator()
        let today = weeks.calendar.startOfDay(for: .now)
        let yesterday = weeks.day(today, shiftedBy: -1)
        let facts = [fact(yesterday, week: weeks.key(for: yesterday), seconds: 0, count: 1),
                     fact(yesterday, week: weeks.key(for: yesterday), seconds: 60),
                     fact(weeks.day(today, shiftedBy: -2), week: "", seconds: 120)]
        XCTAssertEqual(LedgerStatistics.streak(facts, today: today), 2)
        let days = LedgerStatistics.daily(facts, through: today, count: 4)
        XCTAssertEqual(days.map(\.seconds), [0, 120, 60, 0])
        XCTAssertEqual(days.map(\.records), [0, 1, 2, 0])
    }

    func testOnlyIncompleteActionsWithoutACopyAreEligible() {
        let source = UUID()
        XCTAssertTrue(LedgerStatistics.eligibleForRollover(complete: false, source: source, carried: [UUID()]))
        XCTAssertFalse(LedgerStatistics.eligibleForRollover(complete: false, source: source, carried: [source]))
        XCTAssertFalse(LedgerStatistics.eligibleForRollover(complete: true, source: source, carried: []))
    }

    func testRecentNotesHandlesMoreThanEightUniqueItemsWithoutCrash() {
        let summaries = [
            "  ", "", "数字信号处理", "高数复习", "数字信号处理",
            "英语阅读", "算法刷题", "模电实验", "信号与系统",
            "概率论", "线性代数", "英语听力", "数据结构"
        ]
        let notes = ManualSessionSheet.extractRecentNotes(from: summaries, limit: 8)
        XCTAssertEqual(notes, ["数字信号处理", "高数复习", "英语阅读", "算法刷题", "模电实验", "信号与系统", "概率论", "线性代数"])
    }
}
