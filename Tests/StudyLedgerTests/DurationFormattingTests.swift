import XCTest
@testable import StudyLedger

final class DurationFormattingTests: XCTestCase {
    func testWholeHoursAndMinutesFormatting() {
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(-1), "0 分钟")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(0), "0 分钟")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(35), "35 秒")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(45 * 60), "45 分钟")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(60 * 60), "1 小时")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(60 * 60 + 39), "1 小时")
        XCTAssertEqual(LedgerFormat.hoursOrMinutes(198 * 60), "3 小时 18 分钟")
        XCTAssertEqual(LedgerFormat.shortDuration(90 * 60), "1 小时 30 分")
        XCTAssertEqual(LedgerFormat.durationParts(198 * 60, style: .compact),
                       [.init(value: 3, unit: "时"), .init(value: 18, unit: "分")])
        XCTAssertEqual(LedgerFormat.durationParts(0, style: .compact), [.init(value: 0, unit: "分钟")])
    }

    func testDurationProgressFormatsBothSidesIndependently() {
        let examples = [(0, 360, "0 分钟 / 6 小时"), (198, 360, "3 小时 18 分 / 6 小时"),
                        (45, 60, "45 分钟 / 1 小时"), (60, 90, "1 小时 / 1 小时 30 分")]
        for (value, target, expected) in examples {
            let progress = ActionProgress(value: value * 60, target: target * 60, manuallyComplete: false)
            XCTAssertEqual(LedgerFormat.progress(progress, kind: .duration), expected)
        }
    }
}
