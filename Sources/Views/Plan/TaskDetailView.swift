import SwiftData
import SwiftUI

struct TaskDetailView: View {
    let item: ActionItem
    let startFocus: (String?) -> Void
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(FocusPreferences.self) private var preferences
    @Query(sort: \StudySession.startedAt, order: .reverse) private var records: [StudySession]
    @Query private var actions: [ActionItem]
    @State private var manual = false
    @State private var backfill = false
    @State private var feedback = 0
    @State private var successFeedback = 0
    @State private var shimmerDaily = false
    @State private var shimmerWeekly = false
    @State private var lastDailyComplete = false
    @State private var lastWeeklyComplete = false
    @State private var didSeedCompletion = false
    @State private var editTask = false
    @State private var editRecord: StudySession?
    @State private var sessionToDelete: StudySession?
    @State private var showAddSubject = false
    @State private var newSubjectName = ""
    @State private var renamingSubject: SubjectItem?
    @State private var renameSubjectName = ""
    @State private var subjectToDelete: SubjectItem?
    @State private var error: String?

    var body: some View {
        let now = Date.now
        let weeks = WeekCalculator()
        let currentWeek = item.weekKey == weeks.key(for: now)
        let isToday = currentWeek && (item.scope == .week || item.isScheduled(on: now, weeks: weeks))
        let facts = LedgerStore.facts(for: records, actions: actions, weeks: weeks).filter {
            $0.actionItemId == item.id && $0.weekKey == item.weekKey
        }
        let taskRecords = LedgerStore.taskRecords(for: item, sessions: records, facts: facts)
        let checkedIn = facts.contains {
            $0.countDelta > 0 && weeks.calendar.isDate($0.startedAt, inSameDayAs: now)
        }
        List {
            progressSection(now: now, currentWeek: currentWeek, isToday: isToday, facts: facts, checkedIn: checkedIn)
            if item.trackingKind == .duration {
                subjectSection(facts: facts, isToday: isToday)
            }
            scheduleSection
            recordsSection(taskRecords)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RoseInkTheme.surface)
        .toolbarBackground(RoseInkTheme.surface, for: .navigationBar)
        .navigationTitle(item.title)
        .sheet(isPresented: $editTask) {
            ActionEditor(item: item, scope: item.scope, date: .now)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $manual) { ManualSessionSheet(action: item, sync: calendar.autoRecords) }
        .sheet(isPresented: $backfill) {
            if let bounds = checkInDates {
                BackfillCheckInSheet(item: item, dates: bounds).presentationDetents([.medium])
            }
        }
        .sheet(item: $editRecord) { ManualSessionSheet(session: $0, sync: false) }
        .alert("添加\(tagNoun)", isPresented: $showAddSubject) {
            TextField(tagPlaceholder, text: $newSubjectName)
            Button("取消", role: .cancel) { newSubjectName = "" }
            Button("添加") {
                if case .failure(let err) = subjectStore.add(name: newSubjectName, for: ownerKey), err != .empty {
                    self.error = err.localizedDescription
                }
                newSubjectName = ""
            }
        } message: {
            Text("添加后可在详情页、计时和补录中直接按\(tagNoun)记录。")
        }
        .alert("重命名\(tagNoun)", isPresented: Binding(
            get: { renamingSubject != nil },
            set: { if !$0 { renamingSubject = nil } }
        ), presenting: renamingSubject) { subject in
            TextField("\(tagNoun)名称", text: $renameSubjectName)
            Button("取消", role: .cancel) { renamingSubject = nil }
            Button("保存") {
                if case .failure(let err) = subjectStore.rename(id: subject.id, to: renameSubjectName), err != .empty {
                    self.error = err.localizedDescription
                }
                renamingSubject = nil
            }
        } message: { _ in
            Text("仅更新\(tagNoun)名称，不影响已记录的历史学习记录。")
        }
        .confirmationDialog(
            "删除\(tagNoun)『\(subjectToDelete?.name ?? "")』？",
            isPresented: Binding(get: { subjectToDelete != nil }, set: { if !$0 { subjectToDelete = nil } }),
            titleVisibility: .visible,
            presenting: subjectToDelete
        ) { subject in
            Button("删除\(tagNoun)", role: .destructive) {
                subjectStore.delete(id: subject.id)
                subjectToDelete = nil
            }
            Button("取消", role: .cancel) { subjectToDelete = nil }
        } message: { _ in
            Text("历史学习记录会完整保留，仅从\(tagNoun)列表中移除。")
        }
        .confirmationDialog(
            "删除这条学习记录？",
            isPresented: Binding(get: { sessionToDelete != nil }, set: { if !$0 { sessionToDelete = nil } }),
            titleVisibility: .visible,
            presenting: sessionToDelete
        ) { session in
            Button("确认删除", role: .destructive) {
                delete(session)
                sessionToDelete = nil
            }
            Button("取消", role: .cancel) { sessionToDelete = nil }
        } message: { session in
            Text(session.deletionDetails)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        .sensoryFeedback(.success, trigger: successFeedback)
        .onAppear {
            let state = currentCompletionState(facts: facts)
            lastDailyComplete = state.daily
            lastWeeklyComplete = state.weekly
            didSeedCompletion = true
        }
        .onChange(of: detailCompletionDigest(facts: facts)) { _, _ in
            evaluateDetailCompletion(facts: facts)
        }
        .ledgerError($error)
    }

    @ViewBuilder
    private func progressSection(now: Date, currentWeek: Bool, isToday: Bool,
                                 facts: [SessionFact], checkedIn: Bool) -> some View {
        let weeklyProgress = item.progress(with: facts)
        Section("行动进度") {
            VStack(alignment: .leading, spacing: 14) {
                if currentWeek && (item.dailyTargetMinutes != nil || item.scope == .today) {
                    progressBarBlock(label: "今日", progress: item.dailyProgress(on: now, with: facts), shimmer: shimmerDaily)
                } else if currentWeek && item.trackingKind == .duration {
                    HStack {
                        Text("今日已学")
                            .font(.subheadline)
                            .foregroundStyle(RoseInkTheme.textSecondary)
                        Spacer()
                        Text(LedgerFormat.taskActivity(item, value: item.activity(on: now, with: facts)))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(RoseInkTheme.textPrimary)
                    }
                }
                progressBarBlock(label: "本周", progress: weeklyProgress, shimmer: shimmerWeekly)
                actionButtons(isToday: isToday, checkedIn: checkedIn)
                    .padding(.top, 2)
            }
            .padding(.vertical, 6)
            .listRowBackground(RoseInkTheme.surfaceRaised)
        }
    }

    private func progressBarBlock(label: String, progress: ActionProgress, shimmer: Bool) -> some View {
        let fraction = progress.complete ? 1 : max(0, min(1, progress.fraction))
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(RoseInkTheme.textSecondary)
                Spacer()
                Text(LedgerFormat.progress(progress, kind: item.trackingKind))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(RoseInkTheme.textPrimary)
            }
            GeometryReader { geo in
                Capsule()
                    .fill(RoseInkTheme.separator)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(RoseInkTheme.accent)
                            .frame(width: geo.size.width * fraction)
                    }
                    .overlay { ProgressShimmerOverlay(active: shimmer) }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func currentCompletionState(facts: [SessionFact]) -> (daily: Bool, weekly: Bool, isCurrentWeek: Bool) {
        let now = Date.now
        let weeks = WeekCalculator()
        let currentWeek = item.weekKey == weeks.key(for: now)
        let checkedIn = facts.contains {
            $0.countDelta > 0 && weeks.calendar.isDate($0.startedAt, inSameDayAs: now)
        }
        let daily = item.trackingKind == .count ? checkedIn : item.dailyProgress(on: now, with: facts).complete
        let weekly = item.progress(with: facts).complete
        return (daily, weekly, currentWeek)
    }

    private func detailCompletionDigest(facts: [SessionFact]) -> String {
        let s = currentCompletionState(facts: facts)
        return "\(s.daily ? 1 : 0)|\(s.weekly ? 1 : 0)|\(item.isCompleted ? 1 : 0)"
    }

    private func evaluateDetailCompletion(facts: [SessionFact]) {
        let state = currentCompletionState(facts: facts)
        guard didSeedCompletion else {
            lastDailyComplete = state.daily
            lastWeeklyComplete = state.weekly
            didSeedCompletion = true
            return
        }
        let event = MilestoneFeedbackEvaluator.evaluateCompletion(
            wasTaskComplete: lastDailyComplete,
            isTaskComplete: state.daily,
            taskKind: item.trackingKind,
            wasWeeklyComplete: lastWeeklyComplete,
            isWeeklyComplete: state.weekly,
            wasAllTodayComplete: false,
            isAllTodayComplete: false,
            todayTotal: 0,
            isHistoricalBackfill: !state.isCurrentWeek,
            feedbackEnabled: preferences.goalCompletionFeedback,
            celebrationStore: DailyCelebrationStore()
        )
        let weeklyBecameComplete = !lastWeeklyComplete && state.weekly
        let dailyBecameComplete = !lastDailyComplete && state.daily
        lastDailyComplete = state.daily
        lastWeeklyComplete = state.weekly

        if case .singleTask = event {
            successFeedback += 1
            if dailyBecameComplete { shimmerDaily = true }
            if weeklyBecameComplete || item.trackingKind == .count { shimmerWeekly = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                shimmerDaily = false
                shimmerWeekly = false
            }
        }
    }

    @ViewBuilder
    private func actionButtons(isToday: Bool, checkedIn: Bool) -> some View {
        switch item.trackingKind {
        case .duration:
            HStack(spacing: 12) {
                Button { startFocus(nil) } label: {
                    Label("开始计时", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RoseInkTheme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoseInkTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isToday)
                .opacity(isToday ? 1 : 0.45)

                Button { manual = true } label: {
                    Label("补录时长", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RoseInkTheme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoseInkTheme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        case .count:
            HStack(spacing: 12) {
                Button {
                    do {
                        if try DailyCheckInStore.set(!checkedIn, for: item, on: .now, in: context) {
                            feedback += 1
                            if checkedIn { Task { calendar.pushPending(in: context) } }
                        }
                    } catch { self.error = error.localizedDescription }
                } label: {
                    Label(checkedIn ? "取消今日打卡" : "今日打卡",
                          systemImage: checkedIn ? "arrow.uturn.backward" : "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RoseInkTheme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoseInkTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isToday)
                .opacity(isToday ? 1 : 0.45)

                Button { backfill = true } label: {
                    Label("补记打卡", systemImage: "calendar.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RoseInkTheme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoseInkTheme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(checkInDates == nil)
                .opacity(checkInDates == nil ? 0.45 : 1)
            }
        case .check:
            Button {
                item.isCompleted.toggle()
                do { try LedgerStore.save(context); feedback += 1 }
                catch { self.error = error.localizedDescription }
            } label: {
                Label(item.isCompleted ? "取消完成" : "标记完成",
                      systemImage: item.isCompleted ? "arrow.uturn.backward" : "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(item.isCompleted ? RoseInkTheme.accent : RoseInkTheme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(item.isCompleted ? RoseInkTheme.accentSoft : RoseInkTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var ownerKey: String { SubjectStore.ownerKey(for: item.title) }
    private var tagNoun: String { item.title.ledgerTrimmed == "学习" ? "学科" : "子分类" }
    private var tagPlaceholder: String { item.title.ledgerTrimmed == "学习" ? "如：专业课、数据结构与算法" : "如：背单词、听力" }

    @ViewBuilder
    private func subjectSection(facts: [SessionFact], isToday: Bool) -> some View {
        let scopedSubjects = subjectStore.subjects(for: ownerKey)
        Section {
            if scopedSubjects.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("添加常用\(tagNoun)后，可按\(tagNoun)直接开始计时，并在总览按分类统计投入。")
                        .font(.subheadline)
                        .foregroundStyle(RoseInkTheme.textSecondary)
                    Button {
                        newSubjectName = ""
                        showAddSubject = true
                    } label: {
                        Label("添加\(tagNoun)", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(RoseInkTheme.accent)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(RoseInkTheme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
                .listRowBackground(RoseInkTheme.surfaceRaised)
            } else {
                ForEach(scopedSubjects) { subject in
                    let subjectSeconds = facts
                        .filter { $0.categoryName.compare(subject.name, options: .caseInsensitive) == .orderedSame }
                        .reduce(0) { $0 + $1.durationSeconds }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(subject.name)
                                .font(.body.weight(.medium))
                                .foregroundStyle(RoseInkTheme.textPrimary)
                            Text(subjectSeconds > 0 ? "本周已学 \(LedgerFormat.shortDuration(subjectSeconds))" : "本周暂未学习")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(RoseInkTheme.textSecondary)
                        }
                        Spacer()
                        Button {
                            startFocus(subject.name)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(RoseInkTheme.accent)
                                .frame(width: 36, height: 36)
                                .background(RoseInkTheme.accentSoft, in: Circle())
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!isToday)
                        .opacity(isToday ? 1 : 0.45)
                        .accessibilityLabel("开始计时：\(subject.name)")
                    }
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            subjectToDelete = subject
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        Button {
                            renameSubjectName = subject.name
                            renamingSubject = subject
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        .tint(.orange)
                    }
                }
                .onMove { source, destination in
                    subjectStore.move(fromOffsets: source, toOffset: destination, for: ownerKey)
                }
            }
        } header: {
            HStack {
                Text(tagNoun)
                Spacer()
                if !scopedSubjects.isEmpty {
                    Button {
                        newSubjectName = ""
                        showAddSubject = true
                    } label: {
                        Label("添加\(tagNoun)", systemImage: "plus")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(RoseInkTheme.accent)
                    }
                    .textCase(nil)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var scheduleSection: some View {
        Section("目标与日程") {
            Button { editTask = true } label: {
                Label("编辑目标与日程", systemImage: "slider.horizontal.3")
                    .foregroundStyle(RoseInkTheme.accent)
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)
            if let schedule = item.calendarExport {
                LabeledContent("时间", value: schedule.allDay ? "全天" : LedgerFormat.range(schedule.start, schedule.end))
                    .listRowBackground(RoseInkTheme.surfaceRaised)
            }
        }
    }

    private func recordsSection(_ rows: [LedgerStore.TaskRecord]) -> some View {
        Section("本周学习记录") {
            if rows.isEmpty {
                Text("还没有学习记录")
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
            }
            ForEach(rows) { row in
                let session = row.session
                Button { editRecord = session } label: {
                    SessionRow(session: session, showDate: true, crossWeekSeconds: row.crossWeekSeconds)
                }
                    .buttonStyle(.plain)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            sessionToDelete = session
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
            }
        }
    }

    private var checkInDates: ClosedRange<Date>? {
        let weeks = WeekCalculator()
        let today = weeks.calendar.startOfDay(for: .now)
        if item.scope == .today, let scheduled = item.scheduledDay, scheduled <= today {
            let day = weeks.calendar.startOfDay(for: scheduled)
            return day...day
        }
        guard item.scope == .week, let start = weeks.start(of: item.weekKey), start <= today else { return nil }
        return start...min(today, weeks.day(start, shiftedBy: 6))
    }

    private func delete(_ session: StudySession) {
        do {
            try DailyCheckInStore.deleteRecord(session, in: context)
            Task { calendar.pushPending(in: context) }
        } catch { self.error = error.localizedDescription }
    }
}
