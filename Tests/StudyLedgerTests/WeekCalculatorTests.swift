import XCTest
@testable import StudyLedger

final class WeekCalculatorTests: XCTestCase {
    func testISOYearBoundaryAndMondayStart() throws {
        let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let sunday = try XCTUnwrap(weeks.calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 23)))
        let monday = weeks.day(sunday, shiftedBy: 1)
        XCTAssertEqual(weeks.key(for: sunday), "2026-W53")
        XCTAssertEqual(weeks.key(for: monday), "2027-W01")
        XCTAssertEqual(weeks.calendar.component(.day, from: weeks.interval(for: sunday).start), 28)
        XCTAssertEqual(weeks.calendar.component(.hour, from: weeks.interval(for: sunday).start), 0)
    }

    func testWeekUsesCalendarDaysAcrossDaylightSaving() throws {
        let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let sunday = try XCTUnwrap(weeks.calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        let interval = weeks.interval(for: sunday)
        XCTAssertEqual(interval.duration, 167 * 3600)
        XCTAssertEqual(weeks.week(sunday, shiftedBy: 1), interval.end)
    }
}
