import XCTest
@testable import StudyLedger

final class ChartScaleCalculatorTests: XCTestCase {
    func testSubHourAndEmptyChartsUseFifteenMinuteTicks() {
        for maximum in [0, 0.25, 1] {
            let scale = ChartScaleCalculator(maxHours: maximum)
            XCTAssertEqual(scale.domain, 0...1)
            XCTAssertEqual(scale.ticks, [0, 0.25, 0.5, 0.75, 1])
            XCTAssertEqual(scale.ticks.map(scale.label(for:)), ["0", "15分", "30分", "45分", "60分"])
        }
    }

    func testFixedHourlyScalesIncludeUpperLimits() {
        for maximum in [1.01, 4] {
            verify(maximum, ticks: [0, 1, 2, 3, 4])
        }
        for maximum in [4.01, 8] {
            verify(maximum, ticks: [0, 2, 4, 6, 8])
        }
        for maximum in [8.01, 12] {
            verify(maximum, ticks: [0, 3, 6, 9, 12])
        }
    }

    func testLargerRangesUseFourOrSixHourIntervalsRoundedUp() {
        verify(12.01, ticks: [0, 4, 8, 12, 16])
        verify(20, ticks: [0, 4, 8, 12, 16, 20])
        verify(20.01, ticks: [0, 6, 12, 18, 24])
        verify(24, ticks: [0, 6, 12, 18, 24])
        verify(24.5, ticks: [0, 6, 12, 18, 24, 30])
    }

    private func verify(_ maximum: Double, ticks: [Double], file: StaticString = #filePath, line: UInt = #line) {
        let scale = ChartScaleCalculator(maxHours: maximum)
        XCTAssertEqual(scale.ticks, ticks, file: file, line: line)
        XCTAssertTrue(scale.domain.contains(maximum), file: file, line: line)
        XCTAssertEqual(scale.ticks.map(scale.label(for:)), ticks.map { $0 == 0 ? "0" : "\(Int($0))h" }, file: file, line: line)
    }
}
