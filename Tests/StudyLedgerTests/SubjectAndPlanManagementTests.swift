import SwiftData
import XCTest
@testable import StudyLedger

@MainActor
final class SubjectAndPlanManagementTests: XCTestCase {
    func testSubjectStoreAddDedupeRenameDeleteAndPersistence() throws {
        let suiteName = "StudyLedgerTests.SubjectStore.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SubjectStore(defaults: defaults)
        XCTAssertTrue(store.subjects.isEmpty)

        let first = try store.add(name: "  English  ").get()
        XCTAssertEqual(first.name, "English")
        XCTAssertEqual(store.subjects.count, 1)

        // Case-insensitive duplicate is rejected with explicit error.
        XCTAssertEqual(store.add(name: "english"), .failure(.duplicate("english")))
        XCTAssertEqual(store.subjects.count, 1)

        let second = try store.add(name: "数字信号处理").get()
        XCTAssertEqual(store.subjects.map(\.name), ["English", "数字信号处理"])

        // Rename fails on case-insensitive conflict, succeeds on unique name.
        if case .failure(let err) = store.rename(id: second.id, to: "ENGLISH") {
            XCTAssertEqual(err, .duplicate("ENGLISH"))
        } else {
            XCTFail("Expected duplicate error when renaming to conflicting name")
        }
        try store.rename(id: second.id, to: "信号与系统").get()
        XCTAssertEqual(store.subjects.map(\.name), ["English", "信号与系统"])

        // Reload from same UserDefaults verifies persistence.
        let reloaded = SubjectStore(defaults: defaults)
        XCTAssertEqual(reloaded.subjects.map(\.name), ["English", "信号与系统"])

        // Delete persists cleanly.
        reloaded.delete(id: first.id)
        XCTAssertEqual(reloaded.subjects.map(\.name), ["信号与系统"])

        let afterDelete = SubjectStore(defaults: defaults)
        XCTAssertEqual(afterDelete.subjects.map(\.name), ["信号与系统"])
    }

    func testArchiveAndRestoreWeeklyTemplateActionPreservesProgress() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
            WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self,
            configurations: config
        )
        let context = container.mainContext
        let weeks = WeekCalculator()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let weekKey = weeks.key(for: now)

        let template = WeeklyTemplate(title: "健身", categoryName: "健身与运动", kind: .count, target: 3, sortOrder: 1)
        context.insert(template)
        let fitness = template.makeAction(weekKey: weekKey, in: context)
        try LedgerStore.save(context)

        let checkedIn = try DailyCheckInStore.set(true, for: fitness, on: now, in: context)
        XCTAssertTrue(checkedIn)

        // Archive (simulating user accidentally removing from current week).
        fitness.isArchived = true
        try LedgerStore.save(context)

        // Materializing again does NOT duplicate or auto-unarchive.
        try TemplateStore.materialize(weekKey: weekKey, in: context)
        let weekActions = try context.fetch(FetchDescriptor<ActionItem>(predicate: #Predicate { $0.weekKey == weekKey }))
        XCTAssertEqual(weekActions.count, 1)
        XCTAssertTrue(weekActions[0].isArchived)

        // User restores from Manage tab.
        fitness.isArchived = false
        try LedgerStore.save(context)

        let sessions = try context.fetch(FetchDescriptor<StudySession>())
        let facts = LedgerStore.facts(for: sessions, actions: [fitness])
        let progress = fitness.progress(with: facts)
        XCTAssertEqual(progress.value, 1)
        XCTAssertEqual(progress.target, 3)
        XCTAssertFalse(fitness.isArchived)
    }

    func testTimerManagerSubjectStartAndUpdateDraft() throws {
        let suiteName = "StudyLedgerTests.TimerSubject.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let timer = TimerManager(defaults: defaults)
        let action = ActionItem(title: "学习", categoryName: "学习与课程", scope: .week,
                                weekKey: "2026-W51", trackingKind: .duration, targetValue: 2520)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        timer.start(action: action, subject: "数字信号处理", at: start)
        XCTAssertEqual(timer.snapshot?.categoryName, "数字信号处理")
        XCTAssertEqual(timer.snapshot?.linkedActionItemId, action.id)

        // Updating note without passing subject keeps chosen subject intact.
        timer.updateDraft(note: "第四章习题")
        XCTAssertEqual(timer.snapshot?.categoryName, "数字信号处理")
        XCTAssertEqual(timer.snapshot?.draftNote, "第四章习题")

        // Switching subject updates categoryName and persists to UserDefaults.
        timer.updateDraft(subject: "英语阅读")
        XCTAssertEqual(timer.snapshot?.categoryName, "英语阅读")

        let relaunched = TimerManager(defaults: defaults)
        XCTAssertEqual(relaunched.snapshot?.categoryName, "英语阅读")
    }
}
