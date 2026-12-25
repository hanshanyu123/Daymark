import SwiftData
import XCTest
@testable import StudyLedger

@MainActor
final class V010FeatureTests: XCTestCase {
    private let weeks = WeekCalculator(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    func testPausedCrossMidnightSessionUsesSameDailyTotalsForChartHeatmapAndStreak() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let sunday = weeks.day(monday, shiftedBy: -1)
        let start = monday.addingTimeInterval(-1800)
        let end = monday.addingTimeInterval(1800)
        let session = StudySession(title: "学习", summary: "", categoryName: "专业课", startedAt: start,
                                   endedAt: end, durationSeconds: 2700, source: .timer)
        // The first day's 15-minute pause must not be redistributed evenly.
        try session.storeRawSegments([
            FocusSegment(start: start, end: monday.addingTimeInterval(-900)),
            FocusSegment(start: monday, end: end)
        ], splitThresholdMinutes: 15)
        let facts = LedgerStore.facts(for: [session], actions: [], weeks: weeks)
        let bars = LedgerStatistics.daily(facts, through: monday, count: 2, weeks: weeks)
        let heatmap = StudyHeatmap.gridDays(facts, today: monday, weeks: weeks)
        XCTAssertEqual(bars.map(\.seconds), [900, 1800])
        XCTAssertEqual(heatmap.first { $0.date == sunday }?.seconds, bars[0].seconds)
        XCTAssertEqual(heatmap.first { $0.date == monday }?.seconds, bars[1].seconds)
        XCTAssertEqual(LedgerStatistics.streak(facts, today: monday, weeks: weeks), 2)
        XCTAssertEqual(LedgerStatistics.seconds(on: monday, facts: facts, calendar: weeks.calendar), 1800)
        XCTAssertEqual(LedgerStatistics.seconds(on: sunday, facts: facts, calendar: weeks.calendar), 900)
        XCTAssertEqual(facts.reduce(0) { $0 + $1.durationSeconds }, session.durationSeconds)
        XCTAssertEqual(Set(facts.compactMap(\.sessionID)), [session.id])
        XCTAssertEqual(session.startedAt, start)
        XCTAssertEqual(session.endedAt, end)
    }

    func testCrossWeekMapsNewWeekShareIntoMatchingDurationAction() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let start = monday.addingTimeInterval(-1800)
        let end = monday.addingTimeInterval(1800)
        let old = ActionItem(title: "学习", scope: .week, weekKey: weeks.key(for: start),
                             trackingKind: .duration, targetValue: 30)
        let next = ActionItem(title: "学习", scope: .week, weekKey: weeks.key(for: monday),
                              trackingKind: .duration, targetValue: 30)
        old.weeklyTemplateId = UUID()
        next.weeklyTemplateId = old.weeklyTemplateId
        next.dailyTargetMinutes = 30
        let unrelated = ActionItem(title: "学习", scope: .week, weekKey: next.weekKey,
                                   trackingKind: .duration, targetValue: 30)
        let session = StudySession(title: old.title, summary: "", categoryName: "算法", startedAt: start,
                                   endedAt: end, durationSeconds: 3600, source: .timer, actionItemId: old.id)
        session.weekKey = old.weekKey
        try session.storeRawSegments([FocusSegment(start: start, end: end)], splitThresholdMinutes: 5)
        let facts = LedgerStore.facts(for: [session], actions: [old, unrelated, next], weeks: weeks)
        XCTAssertEqual(LedgerStatistics.seconds(in: old.weekKey, facts: facts), 1800)
        XCTAssertEqual(LedgerStatistics.seconds(in: next.weekKey, facts: facts), 1800)
        XCTAssertEqual(old.progress(with: facts).value, 1800)
        XCTAssertEqual(next.progress(with: facts).value, 1800)
        XCTAssertTrue(next.dailyProgress(on: monday, with: facts).complete)
        XCTAssertEqual(unrelated.progress(with: facts).value, 0)

        let unmapped = LedgerStore.facts(for: [session], actions: [old, unrelated], weeks: weeks)
        XCTAssertNil(unmapped.last?.actionItemId)
        XCTAssertEqual(LedgerStatistics.seconds(in: next.weekKey, facts: unmapped), 1800)
    }

    func testLegacyCalendarSegmentsPreserveKnownPauseAcrossWeeks() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let start = monday.addingTimeInterval(-3600)
        let end = monday.addingTimeInterval(1800)
        let session = StudySession(title: "历史计时", summary: "", categoryName: "", startedAt: start,
                                   endedAt: end, durationSeconds: 1800, source: .timer)
        let legacy = [
            FocusSegment(start: start, end: start.addingTimeInterval(600)),
            FocusSegment(start: monday.addingTimeInterval(600), end: end)
        ]
        session.segmentsJSON = String(decoding: try JSONEncoder().encode(legacy), as: UTF8.self)
        let facts = LedgerStore.facts(for: [session], actions: [], weeks: weeks)

        XCTAssertEqual(facts.map(\.durationSeconds), [600, 1200])
        XCTAssertEqual(LedgerStatistics.seconds(in: weeks.key(for: start), facts: facts), 600)
        XCTAssertEqual(LedgerStatistics.seconds(in: weeks.key(for: monday), facts: facts), 1200)
        XCTAssertEqual(facts.reduce(0) { $0 + $1.durationSeconds }, session.durationSeconds)
    }

    func testScheduledTodayActionUsesTheRequestedDayAfterMidnight() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let wednesday = weeks.day(monday, shiftedBy: 2)
        let thursday = weeks.day(wednesday, shiftedBy: 1)
        let start = thursday.addingTimeInterval(-600)
        let end = thursday.addingTimeInterval(1200)
        let item = ActionItem(title: "午夜复习", scope: .today, weekKey: weeks.key(for: wednesday),
                              scheduledDay: wednesday, trackingKind: .duration, targetValue: 20)
        item.hasSchedule = true
        item.scheduledStart = start
        item.scheduledEnd = end
        let session = StudySession(title: item.title, summary: "", categoryName: "", startedAt: start,
                                   endedAt: end, durationSeconds: 1800, source: .timer, actionItemId: item.id)
        let facts = LedgerStore.facts(for: [session], actions: [item], weeks: weeks)

        XCTAssertTrue(item.isScheduled(on: thursday, weeks: weeks))
        XCTAssertTrue(MilestoneFeedbackEvaluator.countsTowardToday(item, on: thursday, weeks: weeks))
        XCTAssertFalse(item.isScheduled(on: weeks.day(thursday, shiftedBy: 1), weeks: weeks))
        XCTAssertEqual(item.dailyProgress(on: wednesday, with: facts).value, 600)
        XCTAssertFalse(item.dailyProgress(on: wednesday, with: facts).complete)
        XCTAssertEqual(item.dailyProgress(on: thursday, with: facts).value, 1200)
        XCTAssertTrue(item.dailyProgress(on: thursday, with: facts).complete)
        XCTAssertEqual(item.progress(with: facts).value, 1800)
        XCTAssertTrue(item.progress(with: facts).complete)
        XCTAssertFalse(LedgerStatistics.eligibleForRollover(complete: item.progress(with: facts).complete,
                                                            source: item.id, carried: []))
    }

    func testTaskDetailsDeduplicateMappedRecordAndShowOnlyItsCurrentWeekSeconds() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let sundayStart = monday.addingTimeInterval(-1800)
        let tuesday = weeks.day(monday, shiftedBy: 1)
        let old = ActionItem(title: "学习", scope: .week, weekKey: weeks.key(for: sundayStart), trackingKind: .duration)
        let current = ActionItem(title: "学习", scope: .week, weekKey: weeks.key(for: monday), trackingKind: .duration)
        let other = ActionItem(title: "英语", scope: .week, weekKey: current.weekKey, trackingKind: .duration)
        old.weeklyTemplateId = UUID()
        current.weeklyTemplateId = old.weeklyTemplateId
        let end = tuesday.addingTimeInterval(600)
        let crossing = StudySession(title: old.title, summary: "长暂停", categoryName: "", startedAt: sundayStart,
                                    endedAt: end, durationSeconds: 3600, source: .timer, actionItemId: old.id)
        crossing.weekKey = old.weekKey
        try crossing.storeRawSegments([
            FocusSegment(start: sundayStart, end: monday),
            FocusSegment(start: monday, end: monday.addingTimeInterval(1200)),
            FocusSegment(start: tuesday, end: end)
        ], splitThresholdMinutes: 5)
        let native = StudySession(title: current.title, summary: "", categoryName: "", startedAt: monday,
                                  endedAt: monday.addingTimeInterval(60), durationSeconds: 60,
                                  source: .manual, actionItemId: current.id)
        native.weekKey = current.weekKey
        let unrelated = StudySession(title: other.title, summary: "", categoryName: "", startedAt: monday,
                                     endedAt: monday.addingTimeInterval(180), durationSeconds: 180,
                                     source: .manual, actionItemId: other.id)
        let records = [native, unrelated, crossing]
        let facts = LedgerStore.facts(for: records, actions: [old, current, other], weeks: weeks)
        let rows = LedgerStore.taskRecords(for: current, sessions: records, facts: facts)

        XCTAssertEqual(rows.map(\.id), [native.id, crossing.id])
        XCTAssertNil(rows.first?.crossWeekSeconds)
        let mapped = try XCTUnwrap(rows.last)
        XCTAssertEqual(mapped.crossWeekSeconds, 1800)
        XCTAssertTrue(mapped.session === crossing)
        XCTAssertEqual(mapped.session.durationSeconds, 3600)
        XCTAssertEqual(mapped.session.startedAt, sundayStart)
        XCTAssertEqual(mapped.session.endedAt, end)
        XCTAssertEqual(current.progress(with: facts).value, 1860)
    }

    func testImportedAndCountOnlyRecordsKeepOriginalDateAndWeek() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let start = monday.addingTimeInterval(-1800)
        let end = monday.addingTimeInterval(1800)
        let imported = StudySession(title: "学习", summary: "", categoryName: "", startedAt: start,
                                    endedAt: end, durationSeconds: 3600, source: .timer)
        imported.weekKey = "2026-W50"
        imported.importedEntryId = "original-export"
        try imported.storeRawSegments([FocusSegment(start: start, end: end)], splitThresholdMinutes: 5)
        let workout = StudySession(title: "健身", summary: "", categoryName: "", startedAt: start,
                                   endedAt: end, durationSeconds: 0, countDelta: 1, source: .workout)
        let facts = LedgerStore.facts(for: [imported, workout], actions: [], weeks: weeks)
        XCTAssertEqual(facts.map(\.startedAt), [start, start])
        XCTAssertEqual(facts.map(\.weekKey), ["2026-W50", workout.weekKey])
        XCTAssertEqual(facts.map(\.durationSeconds), [3600, 0])
        XCTAssertEqual(facts.map(\.countDelta), [0, 1])
        XCTAssertEqual(LedgerStatistics.daily(facts, through: monday, count: 2, weeks: weeks).map(\.seconds), [3600, 0])
    }

    func testManualIntervalProratesIntegerSecondsAcrossDaylightSavingBoundary() throws {
        let local = WeekCalculator(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        let start = try XCTUnwrap(local.calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23)))
        let end = try XCTUnwrap(local.calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 1)))
        let session = StudySession(title: "补录", summary: "", categoryName: "", startedAt: start,
                                   endedAt: end, durationSeconds: 101, source: .manual)
        let facts = LedgerStore.facts(for: [session], actions: [], weeks: local)
        XCTAssertEqual(facts.map(\.durationSeconds), [4, 93, 4])
        XCTAssertEqual(facts.reduce(0) { $0 + $1.durationSeconds }, 101)
    }

    func testEditingNotesRetainsRenamedOrDeletedSubjectUntilExplicitChoice() {
        // Use detached subject values so this test never changes the user's stored subjects.
        let renamed = SubjectItem(name: "数据结构", ownerKey: "学习", sortOrder: 0)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = StudySession(title: "学习", summary: "旧备注", categoryName: "数据结构与算法", startedAt: start,
                                  endedAt: start.addingTimeInterval(60), durationSeconds: 60, source: .manual)
        let base = "学习与课程"
        for subjects in [[renamed], []] {
            var draft = SessionCategoryDraft(original: record.categoryName, initialCategory: record.categoryName, base: base)
            draft.reconcile(base: base, subjects: subjects)
            XCTAssertTrue(draft.showsOriginalSubject(in: subjects))
            record.summary = "更新后的备注"
            record.categoryName = draft.category(base: base)
            XCTAssertEqual(record.categoryName, "数据结构与算法")

            var changedTask = draft
            changedTask.changeAction()
            let englishBase = "语言考试"
            changedTask.reconcile(base: englishBase, subjects: [])
            XCTAssertEqual(changedTask.category(base: englishBase), englishBase)
            draft.select(renamed.name)
            XCTAssertEqual(draft.category(base: base), renamed.name)
            draft.select("")
            XCTAssertEqual(draft.category(base: base), base)
        }
    }

    func testSilkFramePolicyHonorsPowerMotionAndSceneState() {
        XCTAssertEqual(FocusRibbonView.frameInterval(mode: .running, lowPowerMode: false, reduceMotion: false, isActive: true), 1.0 / 24)
        XCTAssertEqual(FocusRibbonView.frameInterval(mode: .running, lowPowerMode: true, reduceMotion: false, isActive: true), 1.0 / 12)
        XCTAssertEqual(FocusRibbonView.frameInterval(mode: .paused, lowPowerMode: false, reduceMotion: false, isActive: true), 1.0 / 15)
        XCTAssertEqual(FocusRibbonView.frameInterval(mode: .standby, lowPowerMode: true, reduceMotion: false, isActive: true), 1.0 / 12)
        XCTAssertNil(FocusRibbonView.frameInterval(mode: .running, lowPowerMode: false, reduceMotion: true, isActive: true))
        XCTAssertNil(FocusRibbonView.frameInterval(mode: .running, lowPowerMode: false, reduceMotion: false, isActive: false))
    }
}
