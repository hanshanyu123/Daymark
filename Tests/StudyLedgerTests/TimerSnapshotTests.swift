import XCTest
@testable import StudyLedger

final class TimerSnapshotTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSnapshot() -> ActiveTimerSnapshot {
        ActiveTimerSnapshot(startedAt: start, runningSince: start,
                            title: "英语阅读", linkedActionItemId: UUID(), linkedGoalId: UUID(),
                            categoryName: "英语", colorToken: "blue")
    }

    func testSnapshotRestoresWallClockElapsedAndLinks() throws {
        let name = "StudyLedgerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let storage = TimerSnapshotStorage(defaults: defaults)
        let snapshot = makeSnapshot()
        storage.save(snapshot)
        let relaunched = try XCTUnwrap(TimerSnapshotStorage(defaults: defaults).load())
        XCTAssertEqual(relaunched, snapshot)
        XCTAssertEqual(relaunched.elapsed(at: start.addingTimeInterval(7293)), 7293)
        storage.save(nil)
        XCTAssertNil(storage.load())
    }

    func testPauseDoesNotCountBackgroundTimeAndResumeKeepsFractions() {
        var snapshot = makeSnapshot()
        snapshot.pause(at: start.addingTimeInterval(81.5))
        XCTAssertTrue(snapshot.isPaused)
        XCTAssertEqual(snapshot.elapsed(at: start.addingTimeInterval(600)), 81.5)
        snapshot.resume(at: start.addingTimeInterval(610))
        XCTAssertFalse(snapshot.isPaused)
        XCTAssertEqual(snapshot.elapsed(at: start.addingTimeInterval(620.5)), 92)
    }

    func testVersionOneStopwatchResumesFromSameSnapshot() throws {
        let snapshot = makeSnapshot()
        let exported = try JSONEncoder().encode(snapshot)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        payload["mode"] = "stopwatch"
        payload["targetSeconds"] = 1500
        let legacy = try JSONSerialization.data(withJSONObject: payload)
        let value = try JSONDecoder().decode(ActiveTimerSnapshot.self, from: legacy)
        XCTAssertEqual(value, snapshot)
        XCTAssertEqual(value.elapsed(at: start.addingTimeInterval(4.5 * 3600)), 16_200)
    }
}
