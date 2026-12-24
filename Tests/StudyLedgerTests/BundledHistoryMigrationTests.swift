import SwiftData
import XCTest
@testable import StudyLedger

final class BundledHistoryMigrationTests: XCTestCase {
    func testBundledResourceMigratesDiskStoreAndKeepsPersonalRecordsAndCalendarIDs() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = directory.appendingPathComponent("ledger.sqlite")
            let suite = "StudyLedger.Migration.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
            let today = try XCTUnwrap(weeks.calendar.date(from: .init(year: 2026, month: 12, day: 17, hour: 12)))
            let key = weeks.key(for: today)
            let personalID = UUID()
            let actionID = try makeLegacyStore(at: store, date: today, weekKey: key, personalID: personalID)

            let schema = Schema([Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
                                 WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: store)])
            let context = container.mainContext
            let before = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first(where: { $0.id == personalID }))
            XCTAssertEqual(before.segmentsJSON, "")
            XCTAssertEqual(before.calendarEventIdentifiersJSON, "")
            XCTAssertEqual(before.calendarIdentifiers, ["personal-calendar"])
            XCTAssertEqual(before.focusSegments.count, 1)
            XCTAssertNotNil(Bundle.main.url(forResource: "InitialHistory", withExtension: "json"))

            try SampleDataSeeder.seedIfNeeded(in: context, now: today, defaults: defaults, weeks: weeks)
            try SampleDataSeeder.seedIfNeeded(in: context, now: today, defaults: defaults, weeks: weeks)
            let sessions = try context.fetch(FetchDescriptor<StudySession>())
            let imported = sessions.filter { $0.importedEntryId != nil }
            XCTAssertEqual(sessions.count, 13)
            XCTAssertEqual(imported.count, 12)
            XCTAssertEqual(Set(imported.map(\.weekKey)), ["2026-W49", "2026-W50"])
            XCTAssertEqual(Set(imported.compactMap(\.importedEntryId)).count, 12)
            XCTAssertTrue(imported.allSatisfy { $0.actionItemId != nil && !$0.isSample && $0.calendarIdentifiers.isEmpty })
            XCTAssertEqual(before.actionItemId, actionID)
            XCTAssertEqual(before.calendarIdentifiers, ["personal-calendar"])
            XCTAssertEqual(before.summary, "今天的真记录")
            XCTAssertEqual(before.durationSeconds, 420)
            let actions = try context.fetch(FetchDescriptor<ActionItem>())
            XCTAssertTrue(actions.contains { $0.id == actionID && $0.calendarEventIdentifier == "personal-action" })
            XCTAssertFalse(actions.contains(where: \.isSample))
            XCTAssertEqual(actions.filter { $0.weekKey == key && $0.weeklyTemplateId != nil }.count, 3)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Goal>()), 0)
            let templates = try context.fetch(FetchDescriptor<WeeklyTemplate>())
            XCTAssertEqual(templates.count, 3)
            XCTAssertFalse(templates.contains(where: \.isSample))
            XCTAssertEqual(Set(try context.fetch(FetchDescriptor<PendingCalendarDeletion>()).compactMap(\.identifier)),
                           ["sample-action", "sample-calendar"])
            XCTAssertTrue(defaults.bool(forKey: SampleDataSeeder.migrationKey))
        }
    }

    @MainActor private func makeLegacyStore(at url: URL, date: Date, weekKey: String, personalID: UUID) throws -> UUID {
        let schema = Schema([Goal.self, GoalMilestone.self, ActionItem.self, V001.StudySession.self,
                             WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(url: url)])
        let context = container.mainContext
        let goal = Goal(title: "旧示范目标", categoryName: "示范")
        goal.isSample = true
        context.insert(goal)
        let template = WeeklyTemplate(title: "旧示范模板", categoryName: "示范", kind: .duration, target: 60)
        template.isSample = true
        context.insert(template)
        let action = ActionItem(title: "今天的真任务", scope: .week, weekKey: weekKey)
        action.calendarEventIdentifier = "personal-action"
        context.insert(action)
        let old = template.makeAction(weekKey: weekKey, in: context, goal: goal)
        old.calendarEventIdentifier = "sample-action"
        let personal = V001.StudySession(id: personalID, date: date, weekKey: weekKey, actionID: action.id)
        personal.summary = "今天的真记录"
        personal.calendarEventIdentifier = "personal-calendar"
        context.insert(personal)
        let sample = V001.StudySession(id: UUID(), date: date, weekKey: weekKey, actionID: old.id)
        sample.isSample = true
        sample.calendarEventIdentifier = "sample-calendar"
        context.insert(sample)
        try context.save()
        return action.id
    }
}

// Same stored SwiftData fields and constraints as the v0.0.1 StudySession entity.
private enum V001 {
    @Model final class StudySession {
        @Attribute(.unique) var id: UUID
        var title: String
        var summary: String
        var categoryName: String
        var colorToken: String
        var startedAt: Date
        var endedAt: Date
        var durationSeconds: Int
        var countDelta: Int
        var sourceRaw: String
        var weekKey: String
        var actionItemId: UUID?
        var goalId: UUID?
        var calendarEventIdentifier: String?
        var calendarLookupStart: Date?
        var calendarSyncStatusRaw = "none"
        var createdAt: Date
        var isSample = false
        var importedEntryId: String?

        init(id: UUID, date: Date, weekKey: String, actionID: UUID) {
            self.id = id
            title = "旧记录"
            summary = ""
            categoryName = "学习"
            colorToken = "blue"
            startedAt = date
            endedAt = date.addingTimeInterval(420)
            durationSeconds = 420
            countDelta = 0
            sourceRaw = "manual"
            self.weekKey = weekKey
            actionItemId = actionID
            createdAt = date
        }
    }
}
