import XCTest
@testable import StudyLedger

final class RecentNotesTests: XCTestCase {
    @MainActor
    func testRecentNotesKeepFirstNonemptyOccurrenceAndRespectLimit() async {
        let summaries = [" 数字信号处理 ", " ", "英语", "英语", "数字信号处理", "卷积"]
        XCTAssertEqual(ManualSessionSheet.extractRecentNotes(from: summaries, limit: 2), ["数字信号处理", "英语"])
        XCTAssertEqual(ManualSessionSheet.extractRecentNotes(from: summaries), ["数字信号处理", "英语", "卷积"])
        XCTAssertEqual(ManualSessionSheet.extractRecentNotes(from: summaries, limit: 0), [])
    }
}
