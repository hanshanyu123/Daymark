import XCTest
@testable import StudyLedger

final class StudyHeatmapScaleTests: XCTestCase {
    func testEmptyAndCountOnlyDaysUseDifferentLevels() {
        XCTAssertEqual(StudyHeatmapScale.level(seconds: 0, records: 0), 0)
        XCTAssertEqual(StudyHeatmapScale.level(seconds: 0, records: 1), 1)
        XCTAssertEqual(StudyHeatmapScale.level(seconds: 0, records: 3), 1)
        XCTAssertEqual(StudyHeatmapScale.level(seconds: 1, records: 0), 1)
    }

    func testDurationTiersChangeExactlyAtEachThreshold() {
        for (minutes, expected) in [(90, 2), (210, 3), (330, 4)] {
            XCTAssertEqual(StudyHeatmapScale.level(seconds: minutes * 60 - 1, records: 1), expected - 1)
            XCTAssertEqual(StudyHeatmapScale.level(seconds: minutes * 60, records: 1), expected)
        }
        XCTAssertEqual(StudyHeatmapScale.level(seconds: 8 * 3600, records: 1), 4)
    }
}
