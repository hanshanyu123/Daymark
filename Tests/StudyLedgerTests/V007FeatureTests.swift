import SwiftData
import XCTest
@testable import StudyLedger

@MainActor
final class V007FeatureTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
            WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    func testSubjectStorePerActionIsolationLegacyMigrationAndMove() throws {
        let suite = "StudyLedgerTests.V007Subjects.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Legacy v0.0.6 JSON without ownerKey must migrate automatically under "学习".
        let legacyJSON = """
        [
          {"id":"11111111-1111-1111-1111-111111111111","name":"专业课","sortOrder":0},
          {"id":"22222222-2222-2222-2222-222222222222","name":"数据结构与算法","sortOrder":1}
        ]
        """
        defaults.set(Data(legacyJSON.utf8), forKey: SubjectStore.storageKey)

        let store = SubjectStore(defaults: defaults)
        XCTAssertEqual(store.subjects(for: "学习").map(\.name), ["专业课", "数据结构与算法"])
        XCTAssertTrue(store.subjects(for: "英语学习").isEmpty)

        // Adding same name under a different action is allowed; duplicate under same action is rejected.
        _ = try store.add(name: "背单词", for: "英语学习").get()
        _ = try store.add(name: "听力", for: "英语学习").get()
        XCTAssertEqual(store.add(name: "背单词", for: "英语学习"), .failure(.duplicate("背单词")))
        XCTAssertEqual(store.subjects(for: "学习").map(\.name), ["专业课", "数据结构与算法"])
        XCTAssertEqual(store.subjects(for: "英语学习").map(\.name), ["背单词", "听力"])

        // Per-owner move reorders only that owner and persists across reloads.
        store.move(fromOffsets: IndexSet(integer: 1), toOffset: 0, for: "学习")
        XCTAssertEqual(store.subjects(for: "学习").map(\.name), ["数据结构与算法", "专业课"])
        XCTAssertEqual(store.subjects(for: "英语学习").map(\.name), ["背单词", "听力"])

        // Migrating owner preserves sub-tags when action is renamed.
        store.migrateOwner(from: "英语学习", to: "英语备考")
        XCTAssertTrue(store.subjects(for: "英语学习").isEmpty)
        XCTAssertEqual(SubjectStore(defaults: defaults).subjects(for: "英语备考").map(\.name), ["背单词", "听力"])
    }

    func testDragReorderSyncsActionItemsAndWeeklyTemplates() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let weekKey = WeekCalculator().key(for: baseDate)

        let t1 = WeeklyTemplate(title: "健身", categoryName: "健身与运动", kind: .count, target: 3, sortOrder: 0)
        let t2 = WeeklyTemplate(title: "学习", categoryName: "学习与课程", kind: .duration, target: 2520, sortOrder: 1)
        let t3 = WeeklyTemplate(title: "英语学习", categoryName: "语言与考试", kind: .duration, target: 420, sortOrder: 2)
        for t in [t1, t2, t3] { context.insert(t) }
        let a1 = t1.makeAction(weekKey: weekKey, in: context)
        let a2 = t2.makeAction(weekKey: weekKey, in: context)
        let a3 = t3.makeAction(weekKey: weekKey, in: context)
        try LedgerStore.save(context)

        // Move "英语学习" (index 2) to top (index 0)
        try ActionPlanCoordinator.reorderActions(
            [a1, a2, a3],
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0,
            templates: [t1, t2, t3],
            in: context
        )
        XCTAssertEqual(a3.sortOrder, 0)
        XCTAssertEqual(a1.sortOrder, 1)
        XCTAssertEqual(a2.sortOrder, 2)
        XCTAssertEqual(t3.sortOrder, 0)
        XCTAssertEqual(t1.sortOrder, 1)
        XCTAssertEqual(t2.sortOrder, 2)
    }

    func testFocusSegmentConfigurablePauseSplitThreshold() {
        let s1 = FocusSegment(start: baseDate, end: baseDate.addingTimeInterval(600))
        // 8-minute pause (480s)
        let s2 = FocusSegment(start: baseDate.addingTimeInterval(1080), end: baseDate.addingTimeInterval(1680))
        // 12-minute pause (720s)
        let s3 = FocusSegment(start: baseDate.addingTimeInterval(2400), end: baseDate.addingTimeInterval(3000))
        let raw = [s1, s2, s3]

        // 5 minutes: splits at both 8m and 12m pauses -> 3 segments
        XCTAssertEqual(FocusSegment.mergedForCalendar(raw, maxPauseGapMinutes: 5).count, 3)
        // 10 minutes: merges 8m pause, splits 12m pause -> 2 segments
        XCTAssertEqual(FocusSegment.mergedForCalendar(raw, maxPauseGapMinutes: 10).count, 2)
        // 15 minutes: merges both -> 1 segment
        XCTAssertEqual(FocusSegment.mergedForCalendar(raw, maxPauseGapMinutes: 15),
                       [FocusSegment(start: s1.start, end: s3.end)])
        // 0 (no split): merges everything into single [start..end]
        XCTAssertEqual(FocusSegment.mergedForCalendar(raw, maxPauseGapMinutes: 0),
                       [FocusSegment(start: s1.start, end: s3.end)])
    }

    func testFreeTimerDefaultAttributionModes() throws {
        let weeks = WeekCalculator(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let date = try XCTUnwrap(weeks.start(of: "2026-W51"))
        let key = weeks.key(for: date)
        let study = ActionItem(title: "学习", scope: .week, weekKey: key, trackingKind: .duration, targetValue: 2520, sortOrder: 1)
        let english = ActionItem(title: "英语学习", scope: .week, weekKey: key, trackingKind: .duration, targetValue: 420, sortOrder: 0)
        let all = [english, study]

        // "" -> auto prefers "学习"
        XCTAssertEqual(DefaultTaskLinker.defaultStudyAction(for: date, in: all, preferredTarget: "", weeks: weeks)?.id, study.id)
        // Specific habit title -> picks "英语学习"
        XCTAssertEqual(DefaultTaskLinker.defaultStudyAction(for: date, in: all, preferredTarget: "英语学习", weeks: weeks)?.id, english.id)
        // "__none__" -> returns nil (no auto attribution)
        XCTAssertNil(DefaultTaskLinker.defaultStudyAction(for: date, in: all, preferredTarget: FocusPreferences.noAutoAttributionToken, weeks: weeks))
    }

    func testDuplicateBlockingAndArchivedTemplateStatusNotInProgress() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let weekKey = WeekCalculator().key(for: baseDate)

        let studyTemplate = WeeklyTemplate(title: "学习", categoryName: "学习与课程", kind: .duration, target: 2520)
        let fitnessTemplate = WeeklyTemplate(title: "健身", categoryName: "健身与运动", kind: .count, target: 3)
        context.insert(studyTemplate)
        context.insert(fitnessTemplate)

        let activeStudy = studyTemplate.makeAction(weekKey: weekKey, in: context)
        let archivedFitness = fitnessTemplate.makeAction(weekKey: weekKey, in: context)
        archivedFitness.isArchived = true
        try LedgerStore.save(context)

        // Archived action must NEVER be reported as .active ("本周进行中")
        XCTAssertEqual(
            ActionPlanCoordinator.templateStatus(for: fitnessTemplate, weekKey: weekKey, actions: [activeStudy, archivedFitness]),
            .archived(archivedFitness)
        )
        XCTAssertEqual(
            ActionPlanCoordinator.templateStatus(for: studyTemplate, weekKey: weekKey, actions: [activeStudy, archivedFitness]),
            .active(activeStudy)
        )

        // Active duplicate blocks creation
        let activeDup = ActionPlanCoordinator.checkDuplicates(
            title: " 学习 ", editingItem: nil, targetWeekKey: weekKey, inTemplate: true,
            actions: [activeStudy, archivedFitness], templates: [studyTemplate, fitnessTemplate]
        )
        XCTAssertTrue(activeDup.isBlocked)
        XCTAssertEqual(activeDup.activeDuplicateTitle, "学习")

        // Archived duplicate for non-template new action blocks creation and offers restore
        let archivedOnly = ActionItem(title: "阅读", scope: .today, weekKey: weekKey)
        archivedOnly.isArchived = true
        let archivedDup = ActionPlanCoordinator.checkDuplicates(
            title: "阅读", editingItem: nil, targetWeekKey: weekKey, inTemplate: false,
            actions: [activeStudy, archivedOnly], templates: [studyTemplate]
        )
        XCTAssertTrue(archivedDup.isBlocked)
        XCTAssertEqual(archivedDup.archivedDuplicate?.id, archivedOnly.id)
    }
}
