import XCTest
@testable import StudyLedger

final class FocusSegmentTests: XCTestCase {
    private let zero = Date(timeIntervalSince1970: 1_800_000_000)

    private func part(_ start: TimeInterval, _ end: TimeInterval) -> FocusSegment {
        FocusSegment(start: zero.addingTimeInterval(start), end: zero.addingTimeInterval(end))
    }

    func testShortPauseMergesAndExactlyFiveMinutesDoesNot() {
        XCTAssertEqual(FocusSegment.mergedForCalendar([part(0, 90), part(389, 430)]), [part(0, 430)])
        XCTAssertEqual(FocusSegment.mergedForCalendar([part(0, 90), part(390, 430)]), [part(0, 90), part(390, 430)])
    }

    func testMixedPauseLengthsUnsortedOverlapsAndNoise() {
        let input = [part(1200, 1290), part(610, 680), part(90, 90.8),
                     part(0, 80), part(88, 190), part(650, 710), part(1350, 1580), part(3000, 2999)]
        XCTAssertEqual(FocusSegment.mergedForCalendar(input), [part(0, 190), part(610, 710), part(1200, 1580)])
    }

    func testLegacySnapshotDecodesMissingFieldsAndPreservesElapsed() throws {
        let snapshot = ActiveTimerSnapshot(startedAt: zero, runningSince: zero.addingTimeInterval(500),
                                           accumulatedSeconds: 75, title: "学习", linkedActionItemId: UUID(),
                                           linkedGoalId: nil, categoryName: "学习", colorToken: "blue")
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
        data.removeValue(forKey: "segments")
        data.removeValue(forKey: "draftNote")
        let restored = try JSONDecoder().decode(ActiveTimerSnapshot.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(restored.id, snapshot.id)
        XCTAssertEqual(restored.draftNote, "")
        XCTAssertEqual(restored.segments, [part(0, 75)])
        XCTAssertEqual(restored.elapsed(at: zero.addingTimeInterval(600)), 175)
    }

    func testFinishKeepsNetSecondsAndPersistsEditableRawSegments() async throws {
        try await MainActor.run {
            let suite = "StudyLedger.FocusSegments.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let timer = TimerManager(defaults: defaults)
            timer.start(action: nil, title: "数字通信作业", at: zero)
            timer.togglePause(at: zero.addingTimeInterval(60))
            timer.togglePause(at: zero.addingTimeInterval(90))
            timer.togglePause(at: zero.addingTimeInterval(150))
            timer.togglePause(at: zero.addingTimeInterval(450))
            timer.updateDraft(note: "做完两道题")
            let finished = try XCTUnwrap(timer.finish(at: zero.addingTimeInterval(480)))
            XCTAssertEqual(finished.segments, [part(0, 60), part(90, 150), part(450, 480)])
            XCTAssertEqual(finished.accumulatedSeconds, 150)
            XCTAssertEqual(finished.draftNote, "做完两道题")
            XCTAssertEqual(timer.snapshot?.segments, [part(0, 60), part(90, 150), part(450, 480)])
            XCTAssertEqual(TimerManager(defaults: defaults).snapshot, timer.snapshot)
        }
    }

    func testNamedFreeTimerBecomesSummaryOnlyForAnEmptyNoteAndAssignedTask() {
        var snapshot = ActiveTimerSnapshot(startedAt: zero, runningSince: zero, title: "数字通信作业",
                                           linkedActionItemId: nil, linkedGoalId: nil, categoryName: "", colorToken: "blue")
        XCTAssertEqual(snapshot.resolvedNote(" ", assignedToTask: true), "数字通信作业")
        XCTAssertEqual(snapshot.resolvedNote(" 自己写的备注 ", assignedToTask: true), "自己写的备注")
        XCTAssertEqual(snapshot.resolvedNote("", assignedToTask: false), "")
        snapshot.title = ActiveTimerSnapshot.defaultTitle
        XCTAssertEqual(snapshot.resolvedNote("", assignedToTask: true), "")
        snapshot.title = "任务本身"
        snapshot.linkedActionItemId = UUID()
        XCTAssertEqual(snapshot.resolvedNote("", assignedToTask: true), "")
    }
}
