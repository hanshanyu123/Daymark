import SwiftData
import XCTest
@testable import StudyLedger

@MainActor
final class V009FeatureTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_800_000_000 - 86_400_000)
    private let weeks = WeekCalculator(timeZone: TimeZone(secondsFromGMT: 0)!)

    private func container() throws -> ModelContainer {
        try ModelContainer(for: Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
                           WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func makeDefaults() throws -> (String, UserDefaults) {
        let suite = "StudyLedger.V009.\(UUID())"
        return (suite, try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    func testWorkoutPersistsThroughRelaunchAndRespectsDailyCap() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try container()
        let context = db.mainContext
        let item = ActionItem(title: "健身", categoryName: LedgerCategory.fitness.rawValue, scope: .week,
                              weekKey: weeks.key(for: day), trackingKind: .count, targetValue: 3)
        context.insert(item)
        try context.save()

        try WorkoutStore(defaults: defaults).start(item, at: day)
        let reopened = WorkoutStore(defaults: defaults)
        let first = try XCTUnwrap(reopened.active)
        XCTAssertEqual(first.start, day)
        XCTAssertEqual(first.actionID, item.id)
        let end = day.addingTimeInterval(23 * 60)
        try reopened.save(first, start: day, end: end, note: " 力量 ", sync: true, in: context, weeks: weeks)
        XCTAssertNil(WorkoutStore(defaults: defaults).active)
        XCTAssertThrowsError(try reopened.save(first, start: day, end: end, note: "", sync: true, in: context, weeks: weeks))

        try reopened.start(item, at: end)
        let second = try XCTUnwrap(reopened.active)
        try reopened.save(second, start: end, end: end.addingTimeInterval(120), note: "有氧", sync: false, in: context, weeks: weeks)

        let records = try context.fetch(FetchDescriptor<StudySession>(sortBy: [SortDescriptor(\.startedAt)]))
        XCTAssertEqual(records.map(\.countDelta), [1, 0])
        XCTAssertEqual(records.map(\.durationSeconds), [0, 0])
        XCTAssertEqual(records.map(\.calendarSyncStatusRaw), ["pending", "none"])
        XCTAssertEqual(records.map(\.isTimedWorkout), [true, true])
        XCTAssertEqual(records.first?.summary, "力量")
        XCTAssertEqual(records.first?.calendarExports.first?.end, end)
        XCTAssertEqual(records.first?.calendarExports.first?.start, day)
    }

    func testUndoPreservesLocalAndLegacyWorkoutThenExplicitDeletionTransfersCount() throws {
        let db = try container()
        let context = db.mainContext
        let item = ActionItem(title: "健身", scope: .week, weekKey: weeks.key(for: day), trackingKind: .count)
        context.insert(item)
        let first = StudySession(title: "健身", summary: "力量", categoryName: "",
                                 startedAt: day, endedAt: day.addingTimeInterval(1800), durationSeconds: 0,
                                 countDelta: 1, source: .manual, actionItemId: item.id)
        first.calendarEventIdentifier = "existing-workout"
        first.calendarSyncStatusRaw = "synced"
        let later = day.addingTimeInterval(3600)
        let second = StudySession(title: "健身", summary: "单车", categoryName: "",
                                  startedAt: later, endedAt: later.addingTimeInterval(1200), durationSeconds: 0,
                                  source: .manual, actionItemId: item.id)
        second.importedEntryId = "watch:legacy-training"
        context.insert(first)
        context.insert(second)
        try context.save()

        XCTAssertTrue(try DailyCheckInStore.set(false, for: item, on: day, in: context, weeks: weeks))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 2)
        XCTAssertEqual(first.countDelta, 0)
        XCTAssertEqual(first.summary, "力量")
        XCTAssertEqual(first.endedAt, day.addingTimeInterval(1800))
        XCTAssertEqual(first.calendarEventIdentifier, "existing-workout")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingCalendarDeletion>()), 0)
        second.countDelta = 1
        try context.save()
        XCTAssertTrue(try DailyCheckInStore.set(false, for: item, on: later, in: context, weeks: weeks))
        XCTAssertTrue(second.isFitnessRecord)
        XCTAssertEqual(second.importedEntryId, "watch:legacy-training")

        first.countDelta = 1
        try context.save()
        try DailyCheckInStore.deleteRecord(first, in: context, weeks: weeks)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 1)
        XCTAssertEqual(second.countDelta, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PendingCalendarDeletion>()).first?.identifier, "existing-workout")
    }

    func testRestDayExcludesUnscheduledWeeklyCountsAndIncludesDailyGoals() {
        let key = weeks.key(for: day)
        let fitness = ActionItem(title: "健身", scope: .week, weekKey: key, trackingKind: .count, targetValue: 3)
        let study = ActionItem(title: "学习", scope: .week, weekKey: key, trackingKind: .duration, targetValue: 2520)
        study.dailyTargetMinutes = 360
        let today = ActionItem(title: "论文", scope: .today, weekKey: key, scheduledDay: day)
        let next = ActionItem(title: "英语", scope: .today, weekKey: key, scheduledDay: weeks.day(day, shiftedBy: 1))
        let ordinary = StudySession(title: "读书", summary: "", categoryName: "", startedAt: day, endedAt: day,
                                    durationSeconds: 0, countDelta: 1, source: .quickCheckIn)
        XCTAssertFalse(ordinary.isFitnessRecord)
        let required = [fitness, study, today, next].filter {
            MilestoneFeedbackEvaluator.countsTowardToday($0, on: day, weeks: weeks)
        }
        XCTAssertEqual(required.map(\.title), ["学习", "论文"])
        fitness.hasSchedule = true
        fitness.scheduledStart = day
        fitness.scheduledEnd = day.addingTimeInterval(1800)
        XCTAssertTrue(MilestoneFeedbackEvaluator.countsTowardToday(fitness, on: day, weeks: weeks))
    }

    func testSubjectChangeSplitsAtSixtyNetSecondsAndSavesRawSegments() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try container()
        let context = db.mainContext
        let timer = TimerManager(defaults: defaults)
        let item = ActionItem(title: "学习", categoryName: "学习与课程", scope: .week,
                              weekKey: weeks.key(for: day), trackingKind: .duration)
        timer.start(action: item, subject: "数学", draftNote: " 证明 ", at: day)
        let id = try XCTUnwrap(timer.snapshot?.id)
        XCTAssertEqual(timer.changeSubject(to: "专业课", at: day.addingTimeInterval(30)), .renamed)
        XCTAssertEqual(timer.snapshot?.id, id)
        timer.togglePause(at: day.addingTimeInterval(30))
        timer.togglePause(at: day.addingTimeInterval(45))
        let boundary = day.addingTimeInterval(75)
        XCTAssertEqual(timer.changeSubject(to: "", at: boundary.addingTimeInterval(-1)), .renamed)
        timer.updateDraft(subject: "专业课")
        XCTAssertEqual(timer.changeSubject(to: "数据结构", at: boundary), .confirmSplit)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 0)
        XCTAssertTrue(try timer.splitSubject(to: "数据结构", sessionID: id, at: boundary, sync: true,
                                             splitThresholdMinutes: 5, in: context))
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(record.id, id)
        XCTAssertEqual(record.categoryName, "专业课")
        XCTAssertEqual(record.summary, "证明")
        XCTAssertEqual(record.durationSeconds, 60)
        XCTAssertEqual(record.focusSegments, [
            FocusSegment(start: day, end: day.addingTimeInterval(30)),
            FocusSegment(start: day.addingTimeInterval(45), end: boundary)
        ])
        XCTAssertEqual(record.calendarExports.count, 1)
        XCTAssertEqual(record.calendarSyncStatusRaw, "pending")
        XCTAssertEqual(timer.snapshot?.runningSince, boundary)
        XCTAssertEqual(timer.snapshot?.draftNote, "")
        XCTAssertEqual(TimerManager(defaults: defaults).snapshot?.categoryName, "数据结构")

        let secondID = try XCTUnwrap(timer.snapshot?.id)
        timer.togglePause(at: boundary.addingTimeInterval(90))
        XCTAssertTrue(try timer.splitSubject(to: item.categoryName, sessionID: secondID,
                                             at: boundary.addingTimeInterval(300), sync: false,
                                             splitThresholdMinutes: 5, in: context))
        XCTAssertEqual(timer.snapshot?.isPaused, true)
        XCTAssertEqual(timer.snapshot?.accumulatedSeconds, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<StudySession>()).first { $0.id == secondID }?.endedAt,
                       boundary.addingTimeInterval(90))
    }

    func testSaveConfirmationBlocksResumeAndStaleFormCannotClearNewState() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let timer = TimerManager(defaults: defaults)
        timer.start(action: nil, at: day)
        let sheet = try XCTUnwrap(timer.beginSave(at: day.addingTimeInterval(60)))
        let result = await timer.handleExternalPause(false, sessionID: sheet.id,
                                                     awaitSync: {}, endExpired: { _ in XCTFail("Valid timer expired") })
        XCTAssertEqual(result, .confirmingSave)
        XCTAssertTrue(timer.canSave(sheet))
        XCTAssertEqual(timer.snapshot?.isPaused, true)
        timer.cancelSave(sheet)
        timer.togglePause(at: day.addingTimeInterval(70))
        XCTAssertFalse(timer.canSave(sheet))
        timer.completeSave(sheet)
        XCTAssertEqual(timer.snapshot?.runningSince, day.addingTimeInterval(70))
        let nextSheet = try XCTUnwrap(timer.beginSave(at: day.addingTimeInterval(90)))
        XCTAssertFalse(timer.canSave(sheet))
        timer.cancelSave(sheet)
        XCTAssertTrue(timer.canSave(nextSheet))
        timer.completeSave(nextSheet)
        XCTAssertNil(timer.snapshot)
    }

    func testExternalPauseIsIdempotentAndOnlyCleansExpiredIdentity() async throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        TimerManager(defaults: defaults).start(action: nil, at: day)
        let timer = TimerManager(defaults: defaults)
        let id = try XCTUnwrap(timer.snapshot?.id)
        let expiredID = UUID()
        var removed: [UUID] = []
        var synchronized = 0
        let paused = await timer.handleExternalPause(true, sessionID: id, at: day.addingTimeInterval(30),
                                                     awaitSync: {
                                                         XCTAssertEqual(TimerSnapshotStorage(defaults: defaults).load()?.isPaused, true)
                                                         synchronized += 1
                                                     }, endExpired: { removed.append($0) })
        let repeated = await timer.handleExternalPause(true, sessionID: id, at: day.addingTimeInterval(31),
                                                       awaitSync: { synchronized += 1 }, endExpired: { removed.append($0) })
        let expired = await timer.handleExternalPause(false, sessionID: expiredID,
                                                      awaitSync: { XCTFail("Expired timer attempted to sync") },
                                                      endExpired: { removed.append($0) })
        XCTAssertEqual(paused, .applied)
        XCTAssertEqual(repeated, .unchanged)
        XCTAssertEqual(expired, .expired)
        XCTAssertEqual(synchronized, 2)
        XCTAssertEqual(removed, [expiredID])
        XCTAssertEqual(timer.snapshot?.id, id)
        XCTAssertEqual(timer.snapshot?.isPaused, true)
        XCTAssertEqual(timer.snapshot?.accumulatedSeconds, 30)
    }

    func testV4BackupRoundTripKeepsRelationshipsAndLocalConflicts() throws {
        let (sourceSuite, sourceDefaults) = try makeDefaults()
        let (targetSuite, targetDefaults) = try makeDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }
        let subjects = SubjectStore(defaults: sourceDefaults)
        let firstSubject = try subjects.add(name: "专业课", for: "学习").get()
        let secondSubject = try subjects.add(name: "数据结构", for: "学习").get()
        _ = try subjects.add(name: "阅读", for: "英语学习").get()
        subjects.move(fromOffsets: IndexSet(integer: 1), toOffset: 0, for: "学习")
        let focus = FocusPreferences(defaults: sourceDefaults)
        focus.calendarSplitThresholdMinutes = 10
        focus.defaultFreeTimerTarget = "学习"
        focus.liveActivityEnabled = false
        focus.goalCompletionFeedback = false
        sourceDefaults.set("old-device-records", forKey: "calendar.records")
        sourceDefaults.set(false, forKey: "calendar.autoRecords")
        targetDefaults.set("local-records", forKey: "calendar.records")

        let key = weeks.key(for: day)
        let goal = Goal(title: "完成复习", categoryName: "学习与课程")
        let milestone = GoalMilestone(title: "第一轮", sortOrder: 0)
        milestone.isCompleted = true
        goal.milestones = [milestone]
        let template = WeeklyTemplate(title: "学习", categoryName: "学习与课程", kind: .duration, target: 2520)
        template.goalId = goal.id
        let item = ActionItem(title: "学习", scope: .week, weekKey: key, trackingKind: .duration)
        item.goal = goal
        item.weeklyTemplateId = template.id
        item.calendarEventIdentifier = "old-plan"
        item.calendarSyncStatusRaw = "pending"
        let record = StudySession(title: "学习", summary: "旧版备注", categoryName: "数据结构", startedAt: day,
                                  endedAt: day.addingTimeInterval(120), durationSeconds: 60, source: .timer,
                                  actionItemId: item.id, goalId: goal.id)
        try record.storeRawSegments([
            FocusSegment(start: day, end: day.addingTimeInterval(30)),
            FocusSegment(start: day.addingTimeInterval(90), end: day.addingTimeInterval(120))
        ], splitThresholdMinutes: 5)
        record.calendarEventIdentifier = "old-event"
        record.calendarSyncStatusRaw = "synced"
        let review = WeeklyReview(weekKey: key)
        review.highlights = "备份复盘"
        let deletion = PendingCalendarDeletion(ownerId: UUID(), identifier: "old-queue", lookupStart: day)

        let url = try DataBackupService.write(goals: [goal], actions: [item], sessions: [record], reviews: [review],
                                              deletions: [deletion], templates: [template], defaults: sourceDefaults)
        let backup = try DataBackupService.read(Data(contentsOf: url))
        XCTAssertEqual(backup.schemaVersion, 4)
        XCTAssertEqual(backup.calendarPreferences?.recordsCalendarId, "old-device-records")
        XCTAssertEqual(backup.subjects?.count, 3)
        let db = try container()
        let context = db.mainContext
        let local = WeeklyReview(weekKey: key)
        local.highlights = "本机复盘"
        context.insert(local)
        try context.save()

        try DataBackupService.restore(backup, in: context, defaults: targetDefaults)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(restored.id, record.id)
        XCTAssertEqual(restored.summary, "旧版备注")
        XCTAssertEqual(restored.categoryName, "数据结构")
        XCTAssertEqual(restored.focusSegments, record.focusSegments)
        XCTAssertEqual(restored.durationSeconds, 60)
        XCTAssertEqual(restored.actionItemId, item.id)
        XCTAssertEqual(restored.goalId, goal.id)
        XCTAssertNil(restored.calendarEventIdentifier)
        XCTAssertEqual(restored.calendarSyncStatusRaw, "none")
        let restoredAction = try XCTUnwrap(context.fetch(FetchDescriptor<ActionItem>()).first)
        XCTAssertEqual(restoredAction.goal?.id, goal.id)
        XCTAssertEqual(restoredAction.goal?.milestones.first?.id, milestone.id)
        XCTAssertEqual(restoredAction.weeklyTemplateId, template.id)
        XCTAssertNil(restoredAction.calendarEventIdentifier)
        XCTAssertEqual(restoredAction.calendarSyncStatusRaw, "none")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingCalendarDeletion>()), 0)
        let newSubjects = SubjectStore(defaults: targetDefaults)
        XCTAssertEqual(newSubjects.subjects(for: "学习").map(\.id), [secondSubject.id, firstSubject.id])
        XCTAssertEqual(newSubjects.subjects(for: "英语学习").map(\.name), ["阅读"])
        XCTAssertFalse(FocusPreferences(defaults: targetDefaults).liveActivityEnabled)
        XCTAssertFalse(FocusPreferences(defaults: targetDefaults).goalCompletionFeedback)
        XCTAssertEqual(FocusPreferences(defaults: targetDefaults).calendarSplitThresholdMinutes, 10)
        XCTAssertEqual(FocusPreferences(defaults: targetDefaults).defaultFreeTimerTarget, "学习")
        XCTAssertFalse(targetDefaults.bool(forKey: "calendar.autoRecords"))
        XCTAssertEqual(targetDefaults.string(forKey: "calendar.records"), "local-records")

        restored.summary = "本机修改"
        try context.save()
        try DataBackupService.restore(backup, in: context, defaults: targetDefaults)
        XCTAssertEqual(restored.summary, "本机修改")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WeeklyReview>()).map(\.highlights), ["本机复盘"])
        XCTAssertEqual(SubjectStore(defaults: targetDefaults).subjects.count, 3)
    }

    func testV3RestorePreservesPreferencesAndRejectsDuplicateIdentifiers() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        FocusPreferences(defaults: defaults).calendarSplitThresholdMinutes = 15
        let record = StudySession(title: "健身", summary: "历史训练", categoryName: LedgerCategory.fitness.rawValue,
                                  startedAt: day, endedAt: day.addingTimeInterval(1800), durationSeconds: 0,
                                  countDelta: 1, source: .manual)
        record.importedEntryId = "watch:original"
        let url = try DataBackupService.write(goals: [], actions: [], sessions: [record], reviews: [],
                                              deletions: [], templates: [], defaults: defaults)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        payload["schemaVersion"] = 3
        for key in ["focusPreferences", "calendarPreferences", "subjects"] { payload.removeValue(forKey: key) }
        var entries = try XCTUnwrap(payload["sessions"] as? [[String: Any]])
        entries[0]["startedAt"] = record.startedAt.ISO8601Format()
        entries[0]["endedAt"] = record.endedAt.ISO8601Format()
        payload["sessions"] = entries
        let backup = try DataBackupService.read(JSONSerialization.data(withJSONObject: payload))
        let db = try container()
        let context = db.mainContext
        try DataBackupService.restore(backup, in: context, defaults: defaults)
        XCTAssertEqual(FocusPreferences(defaults: defaults).calendarSplitThresholdMinutes, 15)
        let imported = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(imported.importedEntryId, "watch:original")
        XCTAssertTrue(imported.isTimedWorkout)
        payload["sessions"] = entries + entries
        XCTAssertThrowsError(try DataBackupService.read(JSONSerialization.data(withJSONObject: payload)))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 1)
    }

    func testRestoreBetweenTwoIndependentlySeededDevicesDeduplicatesAndRelinks() throws {
        let (sourceSuite, sourceDefaults) = try makeDefaults()
        let (targetSuite, targetDefaults) = try makeDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }
        let sourceDB = try container()
        let targetDB = try container()
        let source = sourceDB.mainContext
        let target = targetDB.mainContext
        let day = try XCTUnwrap(weeks.start(of: "2027-W04")).addingTimeInterval(3600)
        try SampleDataSeeder.seedIfNeeded(in: source, now: day, defaults: sourceDefaults, weeks: weeks)
        try SampleDataSeeder.seedIfNeeded(in: target, now: day, defaults: targetDefaults, weeks: weeks)
        let sourceHistory = try source.fetch(FetchDescriptor<StudySession>())
        let targetHistory = try target.fetch(FetchDescriptor<StudySession>())
        XCTAssertEqual(sourceHistory.count, 12)
        XCTAssertEqual(targetHistory.count, 12)
        XCTAssertTrue(Set(sourceHistory.map(\.id)).isDisjoint(with: Set(targetHistory.map(\.id))))
        XCTAssertEqual(Set(sourceHistory.map(\.importedEntryId)), Set(targetHistory.map(\.importedEntryId)))

        let key = weeks.key(for: day)
        let sourceActions = try source.fetch(FetchDescriptor<ActionItem>())
        let targetActions = try target.fetch(FetchDescriptor<ActionItem>())
        let targetTemplates = try target.fetch(FetchDescriptor<WeeklyTemplate>())
        let sourceTemplates = try source.fetch(FetchDescriptor<WeeklyTemplate>())
        let sourceStudy = try XCTUnwrap(sourceActions.first { $0.title == "学习" && $0.weekKey == key })
        let targetStudy = try XCTUnwrap(targetActions.first { $0.title == "学习" && $0.weekKey == key })
        XCTAssertNotEqual(sourceStudy.id, targetStudy.id)
        XCTAssertEqual(targetTemplates.count, 3)
        let sourceTemplate = try XCTUnwrap(sourceTemplates.first { $0.id == sourceStudy.weeklyTemplateId })
        let targetTemplate = try XCTUnwrap(targetTemplates.first { $0.id == targetStudy.weeklyTemplateId })
        sourceTemplate.targetValue = 56 * 60
        sourceTemplate.dailyTargetMinutes = 8 * 60
        sourceStudy.targetValue = sourceTemplate.targetValue
        sourceStudy.dailyTargetMinutes = sourceTemplate.dailyTargetMinutes
        sourceStudy.notes = "旧机修改的行动"
        targetStudy.calendarEventIdentifier = "local-plan"
        let incomingEdited = try XCTUnwrap(sourceHistory.first)
        let targetEdited = try XCTUnwrap(targetHistory.first { $0.importedEntryId == incomingEdited.importedEntryId })
        incomingEdited.summary = "旧机编辑的内置记录"
        targetEdited.calendarEventIdentifier = "local-history"
        targetEdited.calendarSyncStatusRaw = "synced"

        let incomingConflict = try XCTUnwrap(sourceHistory.first { $0.id != incomingEdited.id })
        let targetConflict = try XCTUnwrap(targetHistory.first { $0.importedEntryId == incomingConflict.importedEntryId })
        incomingConflict.summary = "旧机对同一条记录的修改"
        targetConflict.summary = "本机对同一条记录的修改"
        let extra = sourceTemplate.makeAction(weekKey: weeks.key(for: weeks.week(day, shiftedBy: 1)), in: source)
        extra.rolledFromId = sourceStudy.id
        let personal = StudySession(title: "学习", summary: "旧机的个人记录", categoryName: "学习与课程",
                                    startedAt: day, endedAt: day.addingTimeInterval(60), durationSeconds: 60,
                                    source: .manual, actionItemId: sourceStudy.id)
        source.insert(personal)
        let review = WeeklyReview(weekKey: key)
        review.highlights = "旧机填写的复盘"
        source.insert(review)
        let placeholder = WeeklyReview(weekKey: key)
        placeholder.highlights = " "
        placeholder.completedAt = day
        target.insert(placeholder)
        try source.save()
        try target.save()

        let url = try DataBackupService.write(goals: [], actions: sourceActions + [extra], sessions: sourceHistory + [personal],
                                              reviews: try source.fetch(FetchDescriptor<WeeklyReview>()),
                                              deletions: [], templates: sourceTemplates, defaults: sourceDefaults)
        let backup = try DataBackupService.read(Data(contentsOf: url))
        try DataBackupService.restore(backup, in: target, defaults: targetDefaults, weeks: weeks)
        try DataBackupService.restore(backup, in: target, defaults: targetDefaults, weeks: weeks)
        XCTAssertEqual(targetTemplate.dailyTargetMinutes, 8 * 60)
        XCTAssertEqual(targetTemplate.targetValue, 56 * 60)
        XCTAssertNotEqual(targetTemplate.id, sourceTemplate.id)
        XCTAssertEqual(targetStudy.dailyTargetMinutes, 8 * 60)
        XCTAssertEqual(targetStudy.notes, "旧机修改的行动")
        XCTAssertEqual(targetStudy.calendarEventIdentifier, "local-plan")
        XCTAssertEqual(targetEdited.summary, "旧机编辑的内置记录")
        XCTAssertNotEqual(targetEdited.id, incomingEdited.id)
        XCTAssertEqual(targetEdited.calendarEventIdentifier, "local-history")
        XCTAssertEqual(targetEdited.calendarSyncStatusRaw, "synced")
        XCTAssertEqual(targetConflict.summary, "本机对同一条记录的修改")
        let sessions = try target.fetch(FetchDescriptor<StudySession>())
        XCTAssertEqual(sessions.count, 13)
        XCTAssertEqual(sessions.first { $0.id == personal.id }?.actionItemId, targetStudy.id)
        XCTAssertEqual(Set(sessions.compactMap(\.importedEntryId)), Set(targetHistory.compactMap(\.importedEntryId)))
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<WeeklyTemplate>()), 3)
        let restoredActions = try target.fetch(FetchDescriptor<ActionItem>())
        XCTAssertEqual(restoredActions.count, targetActions.count + 1)
        XCTAssertEqual(restoredActions.first { $0.id == extra.id }?.weeklyTemplateId, targetStudy.weeklyTemplateId)
        XCTAssertEqual(restoredActions.first { $0.id == extra.id }?.rolledFromId, targetStudy.id)
        XCTAssertEqual(placeholder.highlights, "旧机填写的复盘")
        XCTAssertEqual(try target.fetch(FetchDescriptor<WeeklyReview>()).filter { $0.weekKey == key }.map(\.id), [placeholder.id])
    }

    func testRestoreKeepsBothWorkoutsButOnlyOneCheckInAfterActionMapping() throws {
        let (sourceSuite, sourceDefaults) = try makeDefaults()
        let (targetSuite, targetDefaults) = try makeDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }
        let sourceDB = try container()
        let targetDB = try container()
        let source = sourceDB.mainContext
        let target = targetDB.mainContext
        let start = weeks.calendar.startOfDay(for: day).addingTimeInterval(8 * 3600)
        try SampleDataSeeder.seedIfNeeded(in: source, now: start, defaults: sourceDefaults, weeks: weeks)
        try SampleDataSeeder.seedIfNeeded(in: target, now: start, defaults: targetDefaults, weeks: weeks)
        let sourceActions = try source.fetch(FetchDescriptor<ActionItem>())
        let targetActions = try target.fetch(FetchDescriptor<ActionItem>())
        let key = weeks.key(for: start)
        let from = try XCTUnwrap(sourceActions.first { $0.title == "健身" && $0.weekKey == key })
        let to = try XCTUnwrap(targetActions.first { $0.title == "健身" && $0.weekKey == key })
        XCTAssertNotEqual(from.id, to.id)
        let duration: TimeInterval = 25 * 60
        let nextStart = start.addingTimeInterval(8 * 3600)
        let incoming = StudySession(title: "健身", summary: "旧机训练", categoryName: from.categoryName,
                                    startedAt: nextStart, endedAt: nextStart.addingTimeInterval(duration),
                                    durationSeconds: 0, countDelta: 1, source: .workout, actionItemId: from.id)
        let local = StudySession(title: "健身", summary: "本机训练", categoryName: to.categoryName,
                                 startedAt: start, endedAt: start.addingTimeInterval(duration),
                                 durationSeconds: 0, countDelta: 1, source: .workout, actionItemId: to.id)
        source.insert(incoming)
        target.insert(local)
        try source.save()
        try target.save()

        let url = try DataBackupService.write(goals: [], actions: sourceActions, sessions: [incoming], reviews: [],
                                              deletions: [], templates: try source.fetch(FetchDescriptor<WeeklyTemplate>()),
                                              defaults: sourceDefaults)
        let backup = try DataBackupService.read(Data(contentsOf: url))
        try DataBackupService.restore(backup, in: target, defaults: targetDefaults, weeks: weeks)
        try DataBackupService.restore(backup, in: target, defaults: targetDefaults, weeks: weeks)
        let matches = try target.fetch(FetchDescriptor<StudySession>()).filter { $0.actionItemId == to.id }
        let restored = try XCTUnwrap(matches.first { $0.id == incoming.id })
        XCTAssertEqual(matches.count, 2)
        XCTAssertEqual(matches.reduce(0) { $0 + $1.countDelta }, 1)
        XCTAssertEqual(local.countDelta, 1)
        XCTAssertEqual(restored.countDelta, 0)
        XCTAssertEqual(restored.summary, "旧机训练")
        XCTAssertEqual(restored.startedAt, nextStart)
        XCTAssertEqual(restored.endedAt, nextStart.addingTimeInterval(duration))
    }

    func testEditingArchivedHistoryKeepsOriginalTaskAndGoalInSameWeek() throws {
        let archived = ActionItem(title: "归档课程", scope: .week, weekKey: weeks.key(for: day), trackingKind: .duration)
        archived.isArchived = true
        archived.goal = Goal(title: "现在的目标", categoryName: "")
        let originalGoal = UUID()
        let record = StudySession(title: "归档课程", summary: "原备注", categoryName: "",
                                  startedAt: day, endedAt: day.addingTimeInterval(60), durationSeconds: 60,
                                  source: .timer, actionItemId: archived.id, goalId: originalGoal)
        record.weekKey = archived.weekKey
        let unchanged = DefaultTaskLinker.recordLink(for: record, selectedID: archived.id, on: day,
                                                     in: [archived], weeks: weeks)
        XCTAssertTrue(unchanged.keepsOriginal)
        XCTAssertEqual(unchanged.actionID, archived.id)
        XCTAssertEqual(unchanged.goalID, originalGoal)
        XCTAssertEqual(unchanged.weekKey, archived.weekKey)

        let unlinked = DefaultTaskLinker.recordLink(for: record, selectedID: nil, on: day, in: [archived], weeks: weeks)
        XCTAssertNil(unlinked.actionID)
        XCTAssertNil(unlinked.goalID)
        let moved = DefaultTaskLinker.recordLink(for: record, selectedID: archived.id,
                                                 on: weeks.week(day, shiftedBy: 1), in: [archived], weeks: weeks)
        XCTAssertNil(moved.actionID)
        XCTAssertNil(moved.goalID)
    }

    func testFreeTimerUsesEnglishSubjectsForMenuSplitAndFinalSave() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try container()
        let context = db.mainContext
        let prefs = FocusPreferences(defaults: defaults)
        prefs.defaultFreeTimerTarget = "英语学习"
        let subjects = SubjectStore(defaults: defaults)
        _ = try subjects.add(name: "听力", for: "英语学习").get()
        _ = try subjects.add(name: "阅读", for: "英语学习").get()
        _ = try subjects.add(name: "数据结构", for: "学习").get()
        let key = weeks.key(for: day)
        let study = ActionItem(title: "学习", scope: .week, weekKey: key, trackingKind: .duration)
        let english = ActionItem(title: "英语学习", scope: .week, weekKey: key, trackingKind: .duration)
        context.insert(study)
        context.insert(english)
        try context.save()
        let actions = [study, english]
        let initial = TimerManager(defaults: defaults)
        let standby = initial.attributedAction(for: nil, at: day, in: actions, weeks: weeks)
        XCTAssertEqual(standby?.id, english.id)
        XCTAssertEqual(subjects.subjects(for: SubjectStore.ownerKey(for: standby?.title)).map(\.name), ["听力", "阅读"])
        initial.start(action: nil, subject: "听力", at: day)

        prefs.defaultFreeTimerTarget = "学习"
        let timer = TimerManager(defaults: defaults)
        let snapshot = try XCTUnwrap(timer.snapshot)
        XCTAssertNil(snapshot.linkedActionItemId)
        XCTAssertEqual(timer.attributedAction(for: snapshot, in: actions, weeks: weeks)?.id, english.id)
        XCTAssertTrue(try timer.splitSubject(to: "阅读", sessionID: snapshot.id, at: day.addingTimeInterval(65),
                                             sync: false, splitThresholdMinutes: 5, in: context, weeks: weeks))
        let first = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(first.actionItemId, english.id)
        XCTAssertEqual(first.categoryName, "听力")
        let confirmation = try XCTUnwrap(timer.beginSave(at: day.addingTimeInterval(130)))
        let final = timer.attributedAction(for: confirmation.snapshot, in: actions, weeks: weeks)
        XCTAssertEqual(final?.id, english.id)
        XCTAssertEqual(confirmation.snapshot.categoryName, "阅读")
        XCTAssertEqual(subjects.subjects(for: SubjectStore.ownerKey(for: final?.title)).map(\.name), ["听力", "阅读"])
    }

    func testRestoreRejectsOversizedNumbersAndMalformedSegmentsBeforePreview() throws {
        let goal = Goal(title: "目标", categoryName: "")
        let milestone = GoalMilestone(title: "进度", sortOrder: 0)
        goal.milestones = [milestone]
        let key = weeks.key(for: day)
        let item = ActionItem(title: "学习", scope: .week, weekKey: key, trackingKind: .duration)
        let template = WeeklyTemplate(title: "学习", categoryName: "", kind: .duration, target: 420)
        let record = StudySession(title: "学习", summary: "", categoryName: "", startedAt: day,
                                  endedAt: day.addingTimeInterval(60), durationSeconds: 60, source: .timer)
        let part = FocusSegment(start: day, end: record.endedAt)
        func encodedText(_ value: some Encodable) throws -> String {
            String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
        record.segmentsJSON = try encodedText([part])
        let url = try DataBackupService.write(goals: [goal], actions: [item], sessions: [record],
                                              reviews: [], deletions: [], templates: [template])
        let valid = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNoThrow(try DataBackupService.read(JSONSerialization.data(withJSONObject: valid)))
        func reject(_ section: String, _ field: String, _ value: Any, line: UInt = #line) throws {
            var payload = valid
            var rows = try XCTUnwrap(payload[section] as? [[String: Any]])
            rows[0][field] = value
            payload[section] = rows
            XCTAssertThrowsError(try DataBackupService.read(JSONSerialization.data(withJSONObject: payload)),
                                 "\(section).\(field)", line: line)
        }
        for section in ["actions", "weeklyTemplates"] {
            for field in ["targetValue", "dailyTargetMinutes", "sortOrder"] {
                try reject(section, field, Int.max)
                try reject(section, field, -1)
            }
        }
        try reject("goals", "targetMinutes", Int.max)
        try reject("goals", "milestones", [["id": milestone.id.uuidString, "title": "进度", "isCompleted": false, "sortOrder": Int.max]])
        try reject("sessions", "durationSeconds", Int.max)
        try reject("sessions", "countDelta", Int.max)
        try reject("sessions", "segmentsJSON", "{}")
        try reject("sessions", "segmentsJSON", try encodedText([FocusSegment(start: part.end, end: part.start)]))
        try reject("sessions", "segmentsJSON", try encodedText([part, part]))
        try reject("sessions", "segmentsJSON", try encodedText([FocusSegment(start: day, end: day.addingTimeInterval(3600))]))
        try reject("sessions", "segmentsJSON", try encodedText(StoredFocusSegments(parts: [part], calendarSplitThresholdMinutes: Int.max)))
        var badPreferences = valid
        var focus = try XCTUnwrap(badPreferences["focusPreferences"] as? [String: Any])
        focus["calendarSplitThresholdMinutes"] = Int.max
        badPreferences["focusPreferences"] = focus
        XCTAssertThrowsError(try DataBackupService.read(JSONSerialization.data(withJSONObject: badPreferences)))
    }

    func testWorkoutKeepsFinishDraftAfterTrackingChangeAndAvoidsInvalidLinks() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try container()
        let context = db.mainContext
        let template = WeeklyTemplate(title: "训练", categoryName: "", kind: .count, target: 3)
        context.insert(template)
        let nextDay = weeks.week(day, shiftedBy: 1)
        let later = nextDay.addingTimeInterval(3600)
        let old = template.makeAction(weekKey: weeks.key(for: day), in: context)
        let current = template.makeAction(weekKey: weeks.key(for: later), in: context)
        let workout = WorkoutStore(defaults: defaults)

        try workout.start(old, at: day)
        old.trackingKindRaw = TrackingKind.duration.rawValue
        try context.save()
        let draft = try XCTUnwrap(workout.runningWorkout(for: old.id))
        try workout.save(draft, start: later, end: later.addingTimeInterval(1), note: "跨周",
                         sync: true, in: context, weeks: weeks)
        let attached = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
        XCTAssertEqual(attached.actionItemId, current.id)
        XCTAssertEqual(attached.countDelta, 1)
        XCTAssertTrue(attached.isFitnessRecord)
        XCTAssertEqual(attached.workoutDurationLabel, "1 分钟")
        XCTAssertTrue(attached.deletionDetails.contains("训练时长 \(attached.workoutDurationLabel)"))

        try workout.start(current, at: later)
        current.isArchived = true
        try context.save()
        try workout.save(XCTUnwrap(workout.runningWorkout(for: current.id)), start: later, end: later.addingTimeInterval(10),
                         note: "保留时段", sync: false, in: context, weeks: weeks)
        let detached = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first { $0.id != attached.id })
        XCTAssertNil(detached.actionItemId)
        XCTAssertNil(detached.goalId)
        XCTAssertEqual(detached.countDelta, 0)
        XCTAssertEqual(detached.calendarSyncStatusRaw, "none")
        XCTAssertTrue(detached.isFitnessRecord)
        XCTAssertTrue(detached.isTimedWorkout)
    }

    func testCrossWeekScheduleCannotEnterTodayCompletionOrCheckIn() throws {
        let db = try container()
        let context = db.mainContext
        let monday = try XCTUnwrap(weeks.start(of: "2027-W04"))
        let before = monday.addingTimeInterval(-60)
        let after = monday.addingTimeInterval(120)
        let item = ActionItem(title: "训练", scope: .today, weekKey: weeks.key(for: before), trackingKind: .count)
        item.hasSchedule = true
        item.scheduledStart = before
        item.scheduledEnd = after
        context.insert(item)
        try context.save()
        XCTAssertFalse(MilestoneFeedbackEvaluator.countsTowardToday(item, on: after, weeks: weeks))
        XCTAssertFalse(DailyCheckInStore.canCheckIn(item, on: after, weeks: weeks))
        XCTAssertFalse(try DailyCheckInStore.set(true, for: item, on: after, in: context, weeks: weeks))

        item.weekKey = weeks.key(for: after)
        XCTAssertTrue(MilestoneFeedbackEvaluator.countsTowardToday(item, on: after, weeks: weeks))
        XCTAssertTrue(DailyCheckInStore.canCheckIn(item, on: after, weeks: weeks))
        XCTAssertTrue(try DailyCheckInStore.set(true, for: item, on: after, in: context, weeks: weeks))
    }

    func testTimerSplitAndFinalDraftResolveTheSameTaskAcrossWeeksAndForFreeTimer() throws {
        let (suite, defaults) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try container()
        let context = db.mainContext
        let monday = try XCTUnwrap(weeks.start(of: "2027-W04"))
        let sunday = monday.addingTimeInterval(-120)
        let template = WeeklyTemplate(title: "学习", categoryName: "学习与课程", kind: .duration, target: 2520)
        context.insert(template)
        let old = template.makeAction(weekKey: weeks.key(for: sunday), in: context)
        let next = template.makeAction(weekKey: weeks.key(for: monday), in: context)
        try context.save()

        for linked in [old, nil] as [ActionItem?] {
            let timer = TimerManager(defaults: defaults)
            timer.start(action: linked, title: linked == nil ? "自由计时标题" : "",
                        subject: "旧科目", at: sunday)
            let firstID = try XCTUnwrap(timer.snapshot?.id)
            XCTAssertTrue(try timer.splitSubject(to: "新科目", sessionID: firstID, at: monday,
                                                 sync: false, splitThresholdMinutes: 5, in: context, weeks: weeks))
            let first = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first { $0.id == firstID })
            XCTAssertEqual(first.actionItemId, old.id)
            timer.togglePause(at: monday.addingTimeInterval(40))
            timer.togglePause(at: monday.addingTimeInterval(45))
            let saved = try XCTUnwrap(timer.beginSave(at: monday.addingTimeInterval(105)))
            let final = DefaultTaskLinker.timerAction(for: saved.snapshot, in: [old, next], preferredTarget: "", weeks: weeks)
            XCTAssertEqual(final?.id, next.id)
            XCTAssertEqual(saved.snapshot.segments.count, 2)
            if linked == nil {
                XCTAssertNil(DefaultTaskLinker.timerAction(for: saved.snapshot, in: [old, next],
                                                          preferredTarget: FocusPreferences.noAutoAttributionToken, weeks: weeks))
                XCTAssertEqual(first.summary, "自由计时标题")
            }
            timer.completeSave(saved)
        }
    }

    func testLiveActivityPausedClockRetainsTwoDigitHoursAndLongTitle() throws {
        let state = StudyTimerAttributes.ContentState(isPaused: true, timerStartDate: day, accumulatedSeconds: 37_530,
                                                      title: "研究生入学考试专业课复习计时",
                                                      subject: "数据结构与算法专项练习", confirmingSave: false)
        let restored = try JSONDecoder().decode(StudyTimerAttributes.ContentState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored, state)
        XCTAssertEqual(restored.pausedClockText, "10:25:30")
    }

    func testCalendarReconcileToleratesEmptyBindingsAndSubsecondSegments() throws {
        let db = try container()
        let context = db.mainContext
        let end = day.addingTimeInterval(0.5)
        let row = StudySession(title: "短计时", summary: "", categoryName: "", startedAt: day,
                               endedAt: end, durationSeconds: 1, source: .timer)
        try row.storeRawSegments([FocusSegment(start: day, end: end)], splitThresholdMinutes: 5)
        row.calendarEventIdentifiersJSON = #"{"identifiers":[],"lookupStarts":[]}"#
        context.insert(row)
        try SessionCalendarSync.reconcile(row, in: context) { event, identifier, lookup in
            XCTAssertEqual(event.start, self.day)
            XCTAssertEqual(event.end, end)
            XCTAssertNil(identifier)
            XCTAssertEqual(lookup, self.day)
            return "new-calendar-id"
        }
        XCTAssertEqual(row.calendarIdentifiers, ["new-calendar-id"])
        XCTAssertEqual(row.calendarExports.count, 1)
    }

    func testRestoreRollsBackDatabaseAndPreferencesWhenPreferenceWriteFails() throws {
        let (suite, sourceDefaults) = try makeDefaults()
        let targetSuite = "StudyLedger.V009.\(UUID())"
        let target = try XCTUnwrap(RejectingDefaults(suiteName: targetSuite))
        defer {
            sourceDefaults.removePersistentDomain(forName: suite)
            target.removePersistentDomain(forName: targetSuite)
        }
        target.set(15, forKey: FocusPreferences.calendarSplitThresholdMinutesKey)
        let item = ActionItem(title: "恢复", scope: .week, weekKey: weeks.key(for: day))
        let url = try DataBackupService.write(goals: [], actions: [item], sessions: [], reviews: [],
                                              deletions: [], templates: [], defaults: sourceDefaults)
        let backup = try DataBackupService.read(Data(contentsOf: url))
        let db = try container()
        target.rejectSubjects = true
        XCTAssertThrowsError(try DataBackupService.restore(backup, in: db.mainContext, defaults: target))
        XCTAssertEqual(try db.mainContext.fetchCount(FetchDescriptor<ActionItem>()), 0)
        XCTAssertEqual(target.integer(forKey: FocusPreferences.calendarSplitThresholdMinutesKey), 15)
        XCTAssertNil(target.object(forKey: SubjectStore.storageKey))
        XCTAssertNil(target.object(forKey: FocusPreferences.defaultFreeTimerTargetKey))
    }
}

private final class RejectingDefaults: UserDefaults {
    var rejectSubjects = false

    override func set(_ value: Any?, forKey key: String) {
        if rejectSubjects && key == SubjectStore.storageKey && value != nil { return }
        super.set(value, forKey: key)
    }
}
