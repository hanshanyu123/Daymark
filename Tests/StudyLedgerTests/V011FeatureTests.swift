import SwiftData
import XCTest
@testable import StudyLedger

@MainActor
final class V011FeatureTests: XCTestCase {
    private let weeks = WeekCalculator(timeZone: TimeZone(identifier: "Asia/Shanghai")!)

    private func record(_ start: Date, seconds: Int, action: ActionItem? = nil,
                        category: String = "", note: String = "") -> StudySession {
        StudySession(title: action?.title ?? "学习", summary: note, categoryName: category,
                     startedAt: start, endedAt: start.addingTimeInterval(TimeInterval(seconds)),
                     durationSeconds: seconds, source: .timer, actionItemId: action?.id)
    }

    private func habit(_ title: String, date: Date, category: String = "") -> ActionItem {
        let action = ActionItem(title: title, categoryName: category, scope: .week, weekKey: weeks.key(for: date),
                                trackingKind: .duration, targetValue: 420)
        action.dailyTargetMinutes = 60
        return action
    }

    func testLatestShortcutRespectsActionAndTemplateAndSkipsEmptyRows() throws {
        let now = Date.now
        let study = habit("学习", date: now, category: "学习与课程")
        let english = habit("英语学习", date: now, category: "语言与考试")
        let prior = habit("学习", date: weeks.week(now, shiftedBy: -1))
        prior.weeklyTemplateId = UUID()
        study.weeklyTemplateId = prior.weeklyTemplateId
        let other = habit("学习", date: now)
        let sessions = [
            record(now, seconds: 60, action: other, category: "其他"),
            record(now.addingTimeInterval(-100), seconds: 60, action: study, category: study.categoryName),
            record(now.addingTimeInterval(-200), seconds: 60, action: english, category: "听力", note: "精听"),
            record(weeks.week(now, shiftedBy: -1), seconds: 60, action: prior, category: "专业课", note: " 复习 ")
        ]
        let actions = [study, english, prior, other]
        let recent = try XCTUnwrap(FocusShortcut.latest(for: study, actions: actions, sessions: sessions))
        XCTAssertEqual(recent.subject, "专业课")
        XCTAssertEqual(recent.note, "复习")
        XCTAssertEqual(recent.label, "专业课 · 复习")
        var draft = SessionCategoryDraft(original: recent.subject, initialCategory: recent.subject ?? "", base: study.categoryName)
        draft.reconcile(base: study.categoryName, subjects: [])
        XCTAssertEqual(draft.category(base: study.categoryName), "专业课")
        draft.changeAction()
        draft.reconcile(base: english.categoryName, subjects: [])
        XCTAssertEqual(draft.category(base: english.categoryName), english.categoryName)
        XCTAssertEqual(FocusShortcut.latest(for: english, actions: actions, sessions: sessions)?.label, "听力 · 精听")
        XCTAssertNil(FocusShortcut.latest(for: english, actions: actions, sessions: [sessions[0]]))
        sessions[2].summary = ""
        XCTAssertEqual(FocusShortcut.latest(for: english, actions: actions, sessions: sessions)?.label, "听力")
        sessions[2].categoryName = english.categoryName
        sessions[2].summary = "背单词"
        let noteOnly = FocusShortcut.latest(for: english, actions: actions, sessions: sessions)
        XCTAssertNil(noteOnly?.subject)
        XCTAssertEqual(noteOnly?.label, "背单词")
    }

    func testPresetStartsInPreviousDayAndSplitPreservesRawSegmentAndNetTime() throws {
        let suite = "Daymark.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try ModelContainer(for: Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let midnight = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let now = midnight.addingTimeInterval(300)
        let start = FocusStart.preset(15, now: now)
        let timer = TimerManager(defaults: defaults)
        XCTAssertNil(timer.snapshot)
        timer.start(action: nil, subject: "算法", draftNote: "树", backdate: start, at: now)
        let running = try XCTUnwrap(timer.snapshot)
        XCTAssertEqual(running.startedAt, midnight.addingTimeInterval(-600))
        XCTAssertEqual(running.runningSince, start.date)
        XCTAssertEqual(running.elapsed(at: now), 900)
        let split = now.addingTimeInterval(120)
        XCTAssertTrue(try timer.splitSubject(to: "英语", sessionID: running.id, at: split, sync: true,
                                             splitThresholdMinutes: 5, in: context, weeks: weeks))
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(saved.focusSegments, [FocusSegment(start: start.date, end: split)])
        XCTAssertEqual(saved.durationSeconds, 1020)
        XCTAssertEqual(saved.summary, "树")
        XCTAssertEqual(saved.calendarSyncStatusRaw, "pending")
        XCTAssertEqual(saved.calendarExports.first?.start, start.date)
        XCTAssertEqual(saved.calendarExports.first?.end, split)
        XCTAssertEqual(LedgerStore.facts(for: [saved], actions: [], weeks: weeks).map(\.durationSeconds), [600, 420])
        XCTAssertEqual(timer.snapshot?.runningSince, split)
        XCTAssertEqual(timer.snapshot?.elapsed(at: split), 0)
    }

    func testCustomTimeLimitsAndFirstSegment() throws {
        let suite = "Daymark.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let day = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let now = day.addingTimeInterval(12 * 3600)
        let earlier = now.addingTimeInterval(-1234)
        let custom = try XCTUnwrap(FocusStart.custom(earlier, now: now, calendar: weeks.calendar))
        XCTAssertNil(FocusStart.custom(now.addingTimeInterval(1), now: now, calendar: weeks.calendar))
        XCTAssertNil(FocusStart.custom(now.addingTimeInterval(-21601), now: now, calendar: weeks.calendar))
        XCTAssertNil(FocusStart.custom(day.addingTimeInterval(-1), now: day.addingTimeInterval(120), calendar: weeks.calendar))
        let timer = TimerManager(defaults: defaults)
        timer.start(action: nil, backdate: custom, at: earlier.addingTimeInterval(-1))
        XCTAssertNil(timer.snapshot)
        timer.start(action: nil, backdate: custom, at: now)
        XCTAssertEqual(timer.snapshot?.startedAt, earlier)
        XCTAssertEqual(timer.snapshot?.elapsed(at: now), 1234)
        timer.togglePause(at: now)
        XCTAssertEqual(timer.snapshot?.segments, [FocusSegment(start: earlier, end: now)])
    }

    func testClockModeFormattingAndPersistence() throws {
        let suite = "Daymark.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = FocusPreferences(defaults: defaults)
        XCTAssertFalse(prefs.hideSeconds)
        XCTAssertEqual(LedgerFormat.focusClock(5075, hideSeconds: false), "01:24:35")
        XCTAssertEqual(LedgerFormat.focusClock(5075, hideSeconds: true), "1 小时 24 分")
        XCTAssertEqual(LedgerFormat.focusClock(1475, hideSeconds: true), "24 分钟")
        XCTAssertEqual(LedgerFormat.focusClock(59, hideSeconds: true), "0 分钟")
        prefs.hideSeconds = true
        XCTAssertTrue(FocusPreferences(defaults: defaults).hideSeconds)
        let backup = BackupFocusPreferences(defaults: defaults)
        XCTAssertEqual(backup.values[FocusPreferences.hideSecondsKey] as? Bool, true)
        let encoded = try JSONEncoder().encode(backup)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "hideSeconds")
        let old = try JSONDecoder().decode(BackupFocusPreferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.values[FocusPreferences.hideSecondsKey])
        prefs.hideSeconds = false
        XCTAssertFalse(FocusPreferences(defaults: defaults).hideSeconds)
    }

    func testWeeklyGoalsUseDailyFactsAndExcludeFutureDays() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let study = habit("学习", date: monday)
        let gym = ActionItem(title: "健身", scope: .week, weekKey: study.weekKey, trackingKind: .count, targetValue: 3)
        let midnight = weeks.day(monday, shiftedBy: 1)
        let crossing = record(midnight.addingTimeInterval(-3600), seconds: 7200, action: study)
        let training = record(monday, seconds: 0, action: gym)
        training.countDelta = 1
        let actions = [study, gym]
        let facts = LedgerStore.facts(for: [crossing, training], actions: actions, weeks: weeks)
        let current = WeeklyGoal.results(for: monday, today: weeks.day(monday, shiftedBy: 2),
                                         actions: actions, facts: facts, weeks: weeks)
        XCTAssertEqual(current.first?.label, "学习 · 截至今日已达标 2 / 3 天")
        XCTAssertEqual(current.first?.missed, ["周三"])
        XCTAssertEqual(current.last?.label, "健身 · 本周 1 / 3 次")
        let past = WeeklyGoal.results(for: monday, today: weeks.day(monday, shiftedBy: 7),
                                      actions: actions, facts: facts, weeks: weeks)
        XCTAssertEqual(past.first?.label, "学习 · 每日达标 2 / 7 天")
        XCTAssertEqual(past.first?.missed, ["周三", "周四", "周五", "周六", "周日"])
    }

    func testSearchFiltersAndSeparatesStudyFromTrainingDuration() {
        let now = Date.now
        let study = record(now, seconds: 1200, category: "SwiftUI", note: "Review")
        let gym = StudySession(title: "健身", summary: "力量", categoryName: "健身与运动", startedAt: now,
                               endedAt: now.addingTimeInterval(1800), durationSeconds: 0, countDelta: 1, source: .workout)
        let count = record(now, seconds: 0, note: "打卡")
        XCTAssertTrue(RecordFilter.all.matches(study, query: " review "))
        XCTAssertTrue(RecordFilter.all.matches(study, query: "SWIFTUI"))
        XCTAssertTrue(RecordFilter.all.matches(study, query: "学习"))
        XCTAssertTrue(RecordFilter.category("swiftui").matches(study, query: "review"))
        XCTAssertFalse(RecordFilter.action("健身").matches(study, query: "review"))
        XCTAssertTrue(RecordFilter.action("健身").matches(gym, query: "力量"))
        XCTAssertEqual(RecordSummary([study, gym, count]).label, "共 3 次 · 累计 20 分钟")
        XCTAssertEqual(RecordSummary([gym, count]).label, "共 2 次 · 训练时长 30 分钟")
        XCTAssertEqual(RecordSummary([count]).label, "共 1 次")
    }

    func testHourlyIntersectionsConserveSecondsAndFindConsecutivePeak() throws {
        let day = try XCTUnwrap(weeks.start(of: "2027-W01"))
        let nine = day.addingTimeInterval(9 * 3600)
        let session = record(nine.addingTimeInterval(-300), seconds: 5400)
        session.endedAt = nine.addingTimeInterval(7200)
        try session.storeRawSegments([
            FocusSegment(start: session.startedAt, end: nine.addingTimeInterval(2700)),
            FocusSegment(start: nine.addingTimeInterval(4800), end: session.endedAt)
        ], splitThresholdMinutes: 5)
        let gym = record(nine, seconds: 3600, category: "健身与运动")
        let old = record(weeks.day(nine, shiftedBy: -28), seconds: 3600)
        let empty = record(nine, seconds: 0)
        let hours = FocusHours(sessions: [gym, session, old, empty], through: day, weeks: weeks)
        XCTAssertEqual(hours.seconds.count, 24)
        XCTAssertEqual(Array(hours.seconds[8...10]), [300, 2700, 2400])
        XCTAssertEqual(hours.seconds.reduce(0, +), session.durationSeconds)
        XCTAssertEqual(hours.peak, 9..<11)
        XCTAssertNil(FocusHours(sessions: [gym, empty, old], through: day, weeks: weeks).peak)
        let partial = record(nine.addingTimeInterval(-30), seconds: 59)
        partial.endedAt = nine.addingTimeInterval(30)
        let rounded = FocusHours(sessions: [partial], through: day, weeks: weeks)
        XCTAssertEqual(rounded.seconds[8] + rounded.seconds[9], 59)
        XCTAssertEqual(rounded.seconds[8], 30)
        let boundary = weeks.day(day, shiftedBy: -27)
        let crossing = record(boundary.addingTimeInterval(-900), seconds: 1800)
        let clipped = FocusHours(sessions: [crossing], through: day, weeks: weeks)
        XCTAssertEqual(clipped.seconds[23], 0)
        XCTAssertEqual(clipped.seconds[0], 900)
        XCTAssertEqual(clipped.peak, 0..<1)
    }
}
