import SwiftData
import XCTest
@testable import StudyLedger

final class RolloverTests: XCTestCase {
    func testRolloverCreatesSingleIndependentCopyAndPreservesHistory() async throws {
        try await MainActor.run {
            let container = try ModelContainer(for: ActionItem.self, Goal.self, GoalMilestone.self, StudySession.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let weeks = WeekCalculator()
            let monday = weeks.interval(for: .now).start
            let week = weeks.key(for: monday)
            let original = ActionItem(title: "复习二叉树", scope: .today, weekKey: week, scheduledDay: monday,
                                      trackingKind: .duration, targetValue: 90)
            original.hasSchedule = true
            original.scheduledStart = monday.addingTimeInterval(3600)
            original.scheduledEnd = monday.addingTimeInterval(7200)
            original.calendarEventIdentifier = "original-event"
            let completed = ActionItem(title: "完成的行动", scope: .week, weekKey: week)
            completed.isCompleted = true
            let session = StudySession(title: original.title, summary: "完成遍历练习", categoryName: "算法",
                                       startedAt: monday, endedAt: monday.addingTimeInterval(1800), durationSeconds: 1800,
                                       source: .manual, actionItemId: original.id)
            context.insert(original)
            context.insert(completed)
            context.insert(session)
            try context.save()

            let facts = LedgerStore.facts(for: [session], actions: [original, completed])
            XCTAssertEqual(try LedgerStore.rollForward([original, completed], facts: facts,
                                                        weekOf: monday, in: context), 1)
            XCTAssertEqual(try LedgerStore.rollForward([original, completed], facts: facts,
                                                        weekOf: monday, in: context), 0)
            let rows = try context.fetch(FetchDescriptor<ActionItem>())
            let copy = try XCTUnwrap(rows.first { $0.rolledFromId == original.id })
            XCTAssertEqual(copy.weekKey, weeks.key(for: weeks.week(monday, shiftedBy: 1)))
            XCTAssertEqual(copy.scheduledDay, weeks.day(monday, shiftedBy: 7))
            XCTAssertEqual(copy.targetValue, 90)
            XCTAssertFalse(copy.hasSchedule)
            XCTAssertNil(copy.calendarEventIdentifier)
            XCTAssertEqual(copy.progress(with: facts).value, 0)
            XCTAssertEqual(original.progress(with: facts).value, 1800)
            XCTAssertEqual(original.weekKey, week)
            XCTAssertEqual(original.calendarEventIdentifier, "original-event")
        }
    }
}
