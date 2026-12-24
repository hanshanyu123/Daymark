import SwiftData
import XCTest
@testable import StudyLedger

final class SessionCalendarSyncTests: XCTestCase {
    private enum Failure: Error { case interrupted }

    func testMultipleExportsRetryEditsAndDeletionQueueWithoutDuplicates() async throws {
        try await MainActor.run {
            let container = try ModelContainer(for: StudySession.self, PendingCalendarDeletion.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let later = start.addingTimeInterval(500)
            let third = start.addingTimeInterval(900)
            let session = StudySession(title: "学习", summary: "作业", categoryName: "课程", startedAt: start,
                                       endedAt: third.addingTimeInterval(60), durationSeconds: 180, source: .timer)
            try session.storeRawSegments([FocusSegment(start: start, end: start.addingTimeInterval(60)),
                                   FocusSegment(start: later, end: later.addingTimeInterval(60)),
                                   FocusSegment(start: third, end: third.addingTimeInterval(60))], splitThresholdMinutes: 5)
            session.calendarEventIdentifier = "legacy-id"
            context.insert(session)
            try context.save()

            let exports = session.calendarExports
            XCTAssertEqual(exports.map(\.start), [start, later, third])
            XCTAssertEqual(Set(exports.map(\.id)).count, 3)
            XCTAssertEqual(exports.first?.id, session.id)
            XCTAssertEqual(exports.first?.title, "学习 · 作业")
            XCTAssertTrue(exports[1].notes.contains("净专注 3 分钟 · 第 2/3 段"))
            XCTAssertEqual(ICSExporter.render(exports).components(separatedBy: "BEGIN:VEVENT").count - 1, 3)

            var calendar: [UUID: (identifier: String, title: String)] = [:]
            XCTAssertThrowsError(try SessionCalendarSync.reconcile(session, in: context) { event, previous, _ in
                if event.id != exports[0].id { throw Failure.interrupted }
                XCTAssertEqual(previous, "legacy-id")
                calendar[event.id] = ("legacy-id", event.title)
                return "legacy-id"
            })
            XCTAssertEqual(session.calendarIdentifiers, ["legacy-id", "", ""])

            session.summary = "订正"
            try SessionCalendarSync.reconcile(session, in: context) { event, previous, _ in
                let id = previous ?? calendar[event.id]?.identifier ?? "event-\(calendar.count)"
                calendar[event.id] = (id, event.title)
                return id
            }
            XCTAssertEqual(calendar.count, 3)
            XCTAssertEqual(Set(calendar.values.map(\.title)), ["学习 · 订正"])
            XCTAssertEqual(session.calendarSyncStatusRaw, "synced")

            let ids = session.calendarIdentifiers
            try session.storeRawSegments(Array(session.focusSegments.prefix(2)), splitThresholdMinutes: 5)
            try SessionCalendarSync.reconcile(session, in: context) { _, previous, _ in try XCTUnwrap(previous) }
            XCTAssertEqual(session.calendarIdentifiers, Array(ids.prefix(2)))
            let removed = try XCTUnwrap(context.fetch(FetchDescriptor<PendingCalendarDeletion>()).first)
            XCTAssertEqual(removed.identifier, ids[2])
            XCTAssertEqual(removed.lookupStart, third)

            SessionCalendarSync.queueDeletion(of: session, in: context)
            context.delete(session)
            try context.save()
            let tombstones = try context.fetch(FetchDescriptor<PendingCalendarDeletion>())
            XCTAssertEqual(Set(tombstones.compactMap(\.identifier)), Set(ids))
            XCTAssertEqual(Set(tombstones.map(\.ownerId)), Set(exports.map(\.id)))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 0)
        }
    }
    func testPartThatReachedCalendarBeforeItsIdentifierWasSavedStillQueuesForDeletion() async throws {
        try await MainActor.run {
            let container = try ModelContainer(for: StudySession.self, PendingCalendarDeletion.self,
                                               configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = container.mainContext
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let resume = start.addingTimeInterval(400)
            let session = StudySession(title: "学习", summary: "", categoryName: "", startedAt: start,
                                       endedAt: resume.addingTimeInterval(30), durationSeconds: 60, source: .timer)
            try session.storeRawSegments([FocusSegment(start: start, end: start.addingTimeInterval(30)),
                                   FocusSegment(start: resume, end: resume.addingTimeInterval(30))], splitThresholdMinutes: 5)
            let removedMarker = session.calendarExports[1].id
            context.insert(session)
            XCTAssertThrowsError(try SessionCalendarSync.reconcile(session, in: context) { input, _, _ in
                if input.id == removedMarker { throw Failure.interrupted }
                return "first-event"
            })

            try session.storeRawSegments(Array(session.focusSegments.prefix(1)), splitThresholdMinutes: 5)
            try SessionCalendarSync.reconcile(session, in: context) { _, previous, _ in try XCTUnwrap(previous) }
            let pending = try XCTUnwrap(context.fetch(FetchDescriptor<PendingCalendarDeletion>()).first)
            XCTAssertEqual(pending.ownerId, removedMarker)
            XCTAssertNil(pending.identifier)
            XCTAssertEqual(pending.lookupStart, resume)
        }
    }

}
