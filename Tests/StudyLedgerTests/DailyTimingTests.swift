import XCTest
@testable import StudyLedger

final class DailyTimingTests: XCTestCase {
    func testStandbyLeavesSnapshotEmptyAndPreventsChangingAnActiveTask() async throws {
        try await MainActor.run {
            let name = "StudyLedgerTests.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let manager = TimerManager(defaults: defaults)
            let storage = TimerSnapshotStorage(defaults: defaults)
            let first = ActionItem(title: "学习", scope: .week, weekKey: "2026-W51")
            let second = ActionItem(title: "英语", scope: .week, weekKey: "2026-W51")
            let now = Date(timeIntervalSince1970: 1_800_000_000)

            XCTAssertEqual(manager.opening(for: first), .standby)
            XCTAssertEqual(manager.opening(for: nil), .standby)
            XCTAssertNil(manager.snapshot)
            XCTAssertNil(storage.load())
            XCTAssertNil(defaults.object(forKey: storage.key))

            manager.start(action: first, at: now)
            let active = try XCTUnwrap(manager.snapshot)
            XCTAssertEqual(manager.opening(for: first), .current)
            XCTAssertEqual(manager.opening(for: second), .occupied("学习"))
            XCTAssertEqual(manager.opening(for: nil), .occupied("学习"))
            manager.start(action: second, at: now.addingTimeInterval(60))
            XCTAssertEqual(manager.snapshot, active)
            XCTAssertEqual(storage.load(), active)

            let draft = try XCTUnwrap(manager.finish(at: now.addingTimeInterval(120)))
            XCTAssertTrue(draft.isPaused)
            XCTAssertEqual(storage.load()?.elapsed(at: now.addingTimeInterval(900)), 120)
            XCTAssertEqual(manager.opening(for: second), .occupied("学习"))
            manager.togglePause(at: now.addingTimeInterval(900))
            XCTAssertEqual(manager.snapshot?.elapsed(at: now.addingTimeInterval(915)), 135)
        }
    }

    func testPresetsChangeOnlyStartAndPreserveEnd() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        var timing = ManualSessionTiming(start: end, end: end)
        for minutes in [30, 60, 90, 120] {
            timing.setDuration(minutes: minutes)
            XCTAssertEqual(timing.end, end)
            XCTAssertEqual(timing.start, end.addingTimeInterval(-Double(minutes) * 60))
        }
    }

    func testStartAfterEndMovesEndForwardByOneHourOrClampsToNow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let priorEnd = now.addingTimeInterval(-7200)
        var timing = ManualSessionTiming(start: priorEnd.addingTimeInterval(1200), end: priorEnd)
        timing.correctStartChange(now: now)
        XCTAssertEqual(timing.end, timing.start.addingTimeInterval(3600))
        timing = ManualSessionTiming(start: now.addingTimeInterval(-900), end: priorEnd)
        timing.correctStartChange(now: now)
        XCTAssertEqual(timing.end, now)
        XCTAssertEqual(timing.end.timeIntervalSince(timing.start), 900)
    }

    func testStartNearNowOrAnEarlierEndGetsAThirtyMinuteWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var timing = ManualSessionTiming(start: now.addingTimeInterval(-30), end: now.addingTimeInterval(-3600))
        timing.correctStartChange(now: now)
        XCTAssertEqual(timing.end, now)
        XCTAssertEqual(timing.start, now.addingTimeInterval(-1800))
        timing.end = now.addingTimeInterval(-7200)
        timing.correctEndChange()
        XCTAssertEqual(timing.start, timing.end.addingTimeInterval(-1800))
    }
}
