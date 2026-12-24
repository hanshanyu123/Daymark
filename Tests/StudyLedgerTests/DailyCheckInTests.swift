import SwiftData
import XCTest
@testable import StudyLedger

final class DailyCheckInTests: XCTestCase {
    func testSameDayCheckInIsIdempotentAndUndoPreservesYesterdayAndTimeRecords() async throws {
        try await MainActor.run {
            let container = try ModelContainer(for: ActionItem.self, Goal.self, GoalMilestone.self,
                                               StudySession.self, PendingCalendarDeletion.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
            let weeks = WeekCalculator(timeZone: zone)
            let today = try XCTUnwrap(weeks.calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 19)))
            let yesterday = weeks.day(today, shiftedBy: -1)
            let item = ActionItem(title: "健身", scope: .week, weekKey: weeks.key(for: today),
                                  trackingKind: .count, targetValue: 3)
            context.insert(item)
            try context.save()
            XCTAssertTrue(try DailyCheckInStore.set(true, for: item, on: yesterday, note: "腿部训练", in: context, weeks: weeks))
            XCTAssertTrue(try DailyCheckInStore.set(true, for: item, on: today, in: context, weeks: weeks))
            XCTAssertFalse(try DailyCheckInStore.set(true, for: item, on: today.addingTimeInterval(20), in: context, weeks: weeks))
            let entries = try context.fetch(FetchDescriptor<StudySession>())
            XCTAssertEqual(entries.count, 2)
            let current = try XCTUnwrap(entries.first { $0.startedAt == today })
            current.calendarEventIdentifier = "fitness-event"
            let timed = StudySession(title: "健身", summary: "步行", categoryName: "",
                                     startedAt: today, endedAt: today.addingTimeInterval(1800), durationSeconds: 1800,
                                     source: .manual, actionItemId: item.id)
            context.insert(timed)
            try context.save()

            XCTAssertTrue(try DailyCheckInStore.set(false, for: item, on: today, in: context, weeks: weeks))
            XCTAssertFalse(try DailyCheckInStore.set(false, for: item, on: today, in: context, weeks: weeks))
            let remaining = try context.fetch(FetchDescriptor<StudySession>())
            XCTAssertEqual(remaining.count, 2)
            XCTAssertEqual(remaining.first { $0.countDelta == 1 }?.startedAt, yesterday)
            XCTAssertEqual(remaining.first { $0.countDelta == 1 }?.summary, "腿部训练")
            XCTAssertTrue(remaining.contains { $0.id == timed.id })
            XCTAssertEqual(try context.fetch(FetchDescriptor<PendingCalendarDeletion>()).first?.identifier, "fitness-event")
        }
    }
}
