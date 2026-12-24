import SwiftData
import XCTest
@testable import StudyLedger

final class DefaultTaskLinkerTests: XCTestCase {
    func testDefaultPrefersLearningAndSkipsCountsArchivesAndOtherWeeks() throws {
        let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let date = try XCTUnwrap(weeks.start(of: "2026-W51"))
        let current = weeks.key(for: date)
        let wrongWeek = action("学习", week: "2026-W50", order: -5)
        let fitness = action("健身", week: current, kind: .count, order: -4)
        let archived = action("学习", week: current, order: -3)
        archived.isArchived = true
        let english = action("英语学习", week: current, order: -2)
        let learning = action("学习", week: current, order: 2)
        let laterLearning = action("学习", week: current, order: 5)
        XCTAssertEqual(DefaultTaskLinker.defaultStudyAction(for: date,
                      in: [wrongWeek, fitness, archived, english, laterLearning, learning], weeks: weeks)?.id, learning.id)
        XCTAssertEqual(DefaultTaskLinker.defaultStudyAction(for: date,
                      in: [wrongWeek, fitness, archived, english], weeks: weeks)?.id, english.id)
        XCTAssertNil(DefaultTaskLinker.defaultStudyAction(for: date, in: [wrongWeek, fitness, archived], weeks: weeks))
    }

    func testMigrationRelinksExistingRecordsPreservingTextTimesAndCalendarAndRunsOnce() async throws {
        try await MainActor.run {
            let container = try Self.makeContainer()
            let context = container.mainContext
            let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
            let start = try XCTUnwrap(weeks.start(of: "2026-W51")).addingTimeInterval(12 * 3600)
            let key = weeks.key(for: start)
            let goal = Goal(title: "课程", categoryName: "学习")
            let learning = action("学习", week: key, order: 2)
            let english = action("英语学习", week: key, order: 1)
            context.insert(goal)
            context.insert(learning)
            context.insert(english)
            learning.goal = goal
            let free = Self.session("数字信号处理", start: start)
            let orphan = Self.session("通信原理", start: start, actionID: UUID(), summary: "做了两道题")
            let exact = Self.session("英语学习", start: start)
            let linked = Self.session("已有链接", start: start, actionID: english.id)
            let sample = Self.session("示范", start: start)
            sample.isSample = true
            let checkIn = StudySession(title: "打卡", summary: "", categoryName: "", startedAt: start,
                                       endedAt: start, durationSeconds: 0, countDelta: 1, source: .quickCheckIn)
            let end = free.endedAt
            free.segmentsJSON = "legacy-segments"
            free.calendarEventIdentifier = "first-event"
            free.calendarEventIdentifiersJSON = #"["first-event","second-event"]"#
            free.calendarLookupStart = start.addingTimeInterval(-600)
            free.calendarSyncStatusRaw = "synced"
            let idsJSON = free.calendarEventIdentifiersJSON
            for session in [free, orphan, exact, linked, sample, checkIn] {
                session.weekKey = key
                context.insert(session)
            }
            try context.save()
            let suite = "StudyLedger.Relink.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }

            try SampleDataSeeder.relinkUnlinkedSessionsIfNeeded(in: context, defaults: defaults, weeks: weeks)
            XCTAssertEqual(free.actionItemId, learning.id)
            XCTAssertEqual(free.goalId, goal.id)
            XCTAssertEqual(free.title, "学习")
            XCTAssertEqual(free.categoryName, learning.categoryName)
            XCTAssertEqual(free.colorToken, learning.colorToken)
            XCTAssertEqual(free.summary, "数字信号处理")
            XCTAssertEqual(orphan.actionItemId, learning.id)
            XCTAssertEqual(orphan.summary, "通信原理 · 做了两道题")
            XCTAssertEqual(exact.actionItemId, english.id)
            XCTAssertEqual(linked.title, "已有链接")
            XCTAssertNil(sample.actionItemId)
            XCTAssertNil(checkIn.actionItemId)
            XCTAssertEqual(free.startedAt, start)
            XCTAssertEqual(free.endedAt, end)
            XCTAssertEqual(free.durationSeconds, 720)
            XCTAssertEqual(free.segmentsJSON, "legacy-segments")
            XCTAssertEqual(free.calendarEventIdentifier, "first-event")
            XCTAssertEqual(free.calendarEventIdentifiersJSON, idsJSON)
            XCTAssertEqual(free.calendarLookupStart, start.addingTimeInterval(-600))
            XCTAssertEqual(free.calendarSyncStatusRaw, "synced")
            XCTAssertTrue(defaults.bool(forKey: SampleDataSeeder.relinkMigrationKey))

            let deliberatelyUnlinked = Self.session("仅按分类记录", start: start)
            deliberatelyUnlinked.weekKey = key
            context.insert(deliberatelyUnlinked)
            try context.save()
            try SampleDataSeeder.relinkUnlinkedSessionsIfNeeded(in: context, defaults: defaults, weeks: weeks)
            XCTAssertNil(deliberatelyUnlinked.actionItemId)
            XCTAssertEqual(deliberatelyUnlinked.title, "仅按分类记录")
            XCTAssertEqual(free.summary, "数字信号处理")
        }
    }

    func testImportReplacesSampleLinksWhenPossibleAndRetainsARealWorkTaskOtherwise() async throws {
        try await MainActor.run {
            let container = try Self.makeContainer()
            let context = container.mainContext
            let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
            let thisWeek = "2026-W51"
            let lastWeek = "2026-W50"
            let date = try XCTUnwrap(weeks.start(of: thisWeek))
            let old = action("学习", week: thisWeek)
            let noReplacement = action("历史速记", week: lastWeek)
            for task in [old, noReplacement] {
                task.isSample = true
                context.insert(task)
            }
            noReplacement.calendarEventIdentifier = "old-sample-schedule"
            noReplacement.hasSchedule = true
            let current = Self.session("学习", start: date, actionID: old.id)
            current.weekKey = thisWeek
            current.calendarEventIdentifier = "current-session-event"
            let older = Self.session("历史速记", start: try XCTUnwrap(weeks.start(of: lastWeek)), actionID: noReplacement.id)
            older.weekKey = lastWeek
            context.insert(current)
            context.insert(older)
            try context.save()

            let json = """
            {"weeks":[{"date":"2026-12-14","tasks":[{"title":"学习","kind":"hours","target":42,"category":"课程"}]}]}
            """
            let payload = try ChengzhangImporter.decode(Data(json.utf8))
            _ = try ChengzhangImporter.apply(payload, in: context, weeks: weeks)
            let rows = try context.fetch(FetchDescriptor<ActionItem>())
            let replacement = try XCTUnwrap(rows.first { $0.weekKey == thisWeek && $0.title == "学习" })
            XCTAssertNotEqual(replacement.id, old.id)
            XCTAssertEqual(current.actionItemId, replacement.id)
            XCTAssertEqual(current.calendarEventIdentifier, "current-session-event")
            XCTAssertTrue(rows.contains { $0.id == older.actionItemId && !$0.isSample && !$0.hasSchedule })
            XCTAssertFalse(rows.contains(where: \.isSample))
            let deletions = try context.fetch(FetchDescriptor<PendingCalendarDeletion>())
            XCTAssertEqual(deletions.compactMap(\.identifier), ["old-sample-schedule"])
        }
    }

    private func action(_ title: String, week: String, kind: TrackingKind = .duration, order: Int = 0) -> ActionItem {
        ActionItem(title: title, categoryName: "课程", colorToken: .pink, scope: .week,
                   weekKey: week, trackingKind: kind, targetValue: 60, sortOrder: order)
    }

    @MainActor private static func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: ActionItem.self, Goal.self, GoalMilestone.self, StudySession.self, WeeklyReview.self,
                           WeeklyTemplate.self, PendingCalendarDeletion.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private static func session(_ title: String, start: Date, actionID: UUID? = nil, summary: String = "") -> StudySession {
        StudySession(title: title, summary: summary, categoryName: "", startedAt: start,
                     endedAt: start.addingTimeInterval(720), durationSeconds: 720, source: .timer, actionItemId: actionID)
    }
}
