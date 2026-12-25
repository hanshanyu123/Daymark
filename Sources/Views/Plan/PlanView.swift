import SwiftData
import SwiftUI

struct PlanView: View {
    private enum Segment: String, CaseIterable { case today = "今天", week = "本周", manage = "管理" }
    private enum Editor: Identifiable {
        case action(ActionItem?, ActionScope)
        var id: String {
            switch self {
            case .action(let item, let scope): return item?.id.uuidString ?? "new-\(scope.rawValue)"
            }
        }
    }

    let startFocus: (ActionItem?, String?, String) -> Void
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(TimerManager.self) private var timer
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendarSync
    @Environment(FocusPreferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: [SortDescriptor(\ActionItem.sortOrder), SortDescriptor(\ActionItem.createdAt)]) private var items: [ActionItem]
    @Query private var templates: [WeeklyTemplate]
    @Query private var sessions: [StudySession]
    @State private var timelineStart = Date.now
    @State private var workout = WorkoutStore()
    @State private var workoutToFinish: WorkoutStore.Draft?
    @State private var segment: Segment = .today
    @State private var weekOffset = 0
    @State private var editor: Editor?
    @State private var selectedAction: ActionItem?
    @State private var pendingDelete: ActionItem?
    @State private var manageModel = PlanManagementModel()
    @State private var feedback = 0
    @State private var successFeedback = 0
    @State private var shimmeringActionId: UUID?
    @State private var poppedActionId: UUID?
    @State private var celebratingAllToday = false
    @State private var lastStates: [UUID: (daily: Bool, weekly: Bool)] = [:]
    @State private var lastAllTodayComplete = false
    @State private var didSeedStates = false
    @State private var error: String?
    private let weeks = WeekCalculator()
    private let celebrationStore = DailyCelebrationStore()

    var body: some View {
        let facts = LedgerStore.facts(for: sessions, actions: items, weeks: weeks)
        TimelineView(.periodic(from: workout.active?.start ?? timelineStart, by: 60)) { timeline in
            List {
                Section {
                    RoseInkTabs(values: Segment.allCases, selection: $segment, title: { $0.rawValue })
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if segment == .today {
                        todayHeadline(timeline.date, facts: facts)
                    } else if segment == .week {
                        weekHeadline(timeline.date, facts: facts)
                    }
                }
                switch segment {
                case .today: todaySections(timeline.date, facts: facts)
                case .week: weekSections(timeline.date, facts: facts)
                case .manage:
                    PlanManagementSections(
                        weekKey: weeks.key(for: timeline.date),
                        model: manageModel,
                        onCreateHabit: { editor = .action(nil, .week) },
                        onEditAction: { editor = .action($0, $0.scope) }
                    )
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .scrollContentBackground(.hidden)
            .background(RoseInkTheme.surface)
        }
        .navigationTitle("计划")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(RoseInkTheme.surface, for: .navigationBar, .tabBar)
        .background(RoseInkTheme.surface.ignoresSafeArea())
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if timer.snapshot == nil {
                    Button { startFocus(nil, nil, "") } label: {
                        Label("自由计时", systemImage: "timer")
                    }
                    .accessibilityLabel("自由计时")
                }
                Button {
                    editor = .action(nil, segment == .today ? .today : .week)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(segment == .manage ? "新建固定习惯" : "新建行动")
            }
        }
        .navigationDestination(item: $selectedAction) { item in
            TaskDetailView(item: item) { subject in startFocus(item, subject, "") }
        }
        .sheet(item: $workoutToFinish) { draft in
            WorkoutRecordSheet(draft: draft, workout: workout, sync: calendarSync.autoRecords)
        }
        .sheet(item: $editor) { route in
            switch route {
            case .action(let item, let scope):
                ActionEditor(item: item, scope: scope,
                             date: segment == .week && weekOffset != 0 ? weeks.week(.now, shiftedBy: weekOffset) : .now)
                    .presentationDetents([.medium, .large])
            }
        }
        .confirmationDialog(
            deleteDialogTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { item in
            if item.weeklyTemplateId != nil {
                Button("仅移出本周", role: .destructive) {
                    archiveFromWeek(item)
                    pendingDelete = nil
                }
                Button("停用每周重复并移出", role: .destructive) {
                    disableTemplateAndRemove(item)
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } else {
                Button("确认删除", role: .destructive) {
                    deleteNonTemplate(item)
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            }
        } message: { item in
            if item.weeklyTemplateId != nil {
                Text("历史学习记录会完整保留，你随时可在「设置 → 已移出的行动与恢复」中恢复『\(item.title)』。")
            } else {
                Text("删除『\(item.title)』不会影响已记录的历史学习时长与打卡记录。")
            }
        }
        .planManagementDialogs(manageModel)
        .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        .sensoryFeedback(.success, trigger: successFeedback)
        .onAppear { seedCompletionBaseline(facts: facts) }
        .onChange(of: todayCompletionDigest(facts: facts)) { _, _ in
            evaluateTodayTransitions(facts: facts)
        }
        .ledgerError($error)
    }

    private var deleteDialogTitle: String {
        guard let item = pendingDelete else { return "删除行动？" }
        return item.weeklyTemplateId != nil ? "移出固定习惯『\(item.title)』？" : "删除行动『\(item.title)』？"
    }

    @ViewBuilder private func todayHeadline(_ now: Date, facts: [SessionFact]) -> some View {
        let completion = computeTodaySnapshot(now: now, facts: facts)
        let todaySeconds = LedgerStatistics.seconds(on: now, facts: facts, calendar: weeks.calendar)
        PlanStudyHeadline(
            title: "今日已学",
            seconds: todaySeconds,
            completed: completion.completed,
            total: completion.total,
            isTodaySummary: true,
            celebrating: celebratingAllToday
        )
            .listRowInsets(EdgeInsets(top: 18, leading: 2, bottom: 8, trailing: 2))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder private func weekHeadline(_ now: Date, facts: [SessionFact]) -> some View {
        let date = weeks.week(now, shiftedBy: weekOffset)
        let key = weeks.key(for: date)
        let all = items.filter { !$0.isArchived && $0.weekKey == key }
        let total = LedgerStatistics.seconds(in: key, facts: facts)
        let done = all.filter { $0.progress(with: facts).complete }.count
        PlanStudyHeadline(title: "本周已学", seconds: total, completed: done, total: all.count)
            .listRowInsets(EdgeInsets(top: 18, leading: 2, bottom: 6, trailing: 2))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        WeekSwitcher(offset: $weekOffset, today: now)
            .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 6, trailing: 2))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder private func todaySections(_ now: Date, facts: [SessionFact]) -> some View {
        let dayStart = weeks.calendar.startOfDay(for: now)
        let dayEnd = weeks.day(dayStart, shiftedBy: 1)
        let key = weeks.key(for: now)
        let today = items.filter {
            !$0.isArchived && $0.weekKey == key && ($0.scope == .week ||
                $0.isScheduled(on: now, weeks: weeks))
        }
        let checkedIn = checkedInActions(on: now)
        let schedule = items.filter {
            guard !$0.isArchived, let start = $0.scheduledStart, let end = $0.scheduledEnd else { return false }
            return $0.hasSchedule && start < dayEnd && end > dayStart
        }.sorted { ($0.scheduledStart ?? now) < ($1.scheduledStart ?? now) }
        if !schedule.isEmpty {
            Section {
                ForEach(schedule) { item in
                    Button { editor = .action(item, item.scope) } label: {
                        HStack(spacing: 10) {
                            Capsule().fill(RoseInkTheme.accent)
                                .frame(width: 3, height: 27).accessibilityHidden(true)
                            if let start = item.scheduledStart, let end = item.scheduledEnd {
                                Text(item.isAllDay ? "全天" : LedgerFormat.range(max(start, dayStart), min(end, dayEnd)))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(item.title).foregroundStyle(RoseInkTheme.textPrimary)
                            Spacer()
                            SyncGlyph(raw: item.calendarSyncStatusRaw).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                    .listRowSeparatorTint(RoseInkTheme.separator)
                }
            } header: {
                sectionHeader("今日日程")
            }
        }
        actionSection(title: "今日行动", items: today, day: now, now: now, facts: facts, checkedIn: checkedIn, allowCheckIn: true)
        if let active = workout.active, !today.contains(where: { $0.id == active.actionID }) {
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text(active.title)
                        WorkoutElapsedLabel(title: active.title, elapsed: now.timeIntervalSince(active.start))
                    }
                    Spacer()
                    workoutButton(running: true, title: active.title) { workoutToFinish = active }
                }
            }
        }
    }

    @ViewBuilder private func weekSections(_ now: Date, facts: [SessionFact]) -> some View {
        let date = weeks.week(now, shiftedBy: weekOffset)
        let key = weeks.key(for: date)
        let weekly = items.filter { !$0.isArchived && $0.scope == .week && $0.weekKey == key }
        let all = items.filter { !$0.isArchived && $0.weekKey == key }
        let total = LedgerStatistics.seconds(in: key, facts: facts)
        let checkedIn = weekOffset == 0 ? checkedInActions(on: now) : []
        let done = all.filter { $0.progress(with: facts).complete }.count
        actionSection(title: "本周行动", items: weekly, day: nil, now: now, facts: facts, checkedIn: checkedIn, allowCheckIn: weekOffset == 0)
        Section {
            NavigationLink {
                WeeklyReviewView(date: date)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Label(weekOffset == 0 ? "本周复盘" : "周复盘", systemImage: "book.closed")
                        .font(.body.weight(.medium))
                    Text("已投入 \(LedgerFormat.hoursOrMinutes(total)) · 完成 \(done)/\(all.count)")
                        .font(.subheadline).foregroundStyle(RoseInkTheme.textSecondary)
                }
                .foregroundStyle(RoseInkTheme.textPrimary)
                .padding(.vertical, 4)
            }
            .listRowBackground(RoseInkTheme.surfaceRaised)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(RoseInkTheme.textPrimary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func checkedInActions(on date: Date) -> Set<UUID> {
        Set(sessions.compactMap {
            $0.countDelta > 0 && weeks.calendar.isDate($0.startedAt, inSameDayAs: date) ? $0.actionItemId : nil
        })
    }

    @ViewBuilder
    private func actionSection(title: String, items: [ActionItem], day: Date?, now: Date, facts: [SessionFact],
                               checkedIn: Set<UUID>, allowCheckIn: Bool) -> some View {
        Section {
            if items.isEmpty {
                Text(day == nil ? "这一周还没有行动" : "还没有今日行动")
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
            } else {
                ForEach(items) { item in
                    actionRow(item, day: day, now: now, facts: facts, checkedIn: checkedIn.contains(item.id),
                              allowCheckIn: allowCheckIn)
                        .listRowInsets(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 14))
                        .listRowBackground(RoseInkTheme.surfaceRaised)
                        .listRowSeparatorTint(RoseInkTheme.separator)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = item
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                toggle(item)
                            } label: {
                                Label(item.isCompleted ? "取消完成" : "完成", systemImage: "checkmark")
                            }
                            .tint(RoseInkTheme.accent)
                            Button {
                                postpone(item, facts: facts)
                            } label: {
                                Label("顺延", systemImage: "arrow.right")
                            }
                            .tint(.orange)
                        }
                }
                .onMove { source, destination in
                    do {
                        try ActionPlanCoordinator.reorderActions(
                            items,
                            fromOffsets: source,
                            toOffset: destination,
                            templates: templates,
                            in: context
                        )
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
        } header: {
            sectionHeader(title)
        }
    }

    private func actionRow(_ item: ActionItem, day: Date?, now: Date, facts: [SessionFact],
                           checkedIn: Bool, allowCheckIn: Bool) -> some View {
        let progress = day.map { item.dailyProgress(on: $0, with: facts) } ?? item.progress(with: facts)
        let period = day == nil || (item.scope == .week && item.dailyTargetMinutes == nil) ? "本周" : "今日"
        let running = workout.runningWorkout(for: item.id)
        let suffix = item.trackingKind == .count && checkedIn && running == nil ? " · 今日已打卡" : ""
        let canCheckIn = allowCheckIn && DailyCheckInStore.canCheckIn(item, on: now, weeks: weeks)
        return HStack(spacing: 2) {
            Button {
                selectedAction = item
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(RoseInkTheme.textPrimary)
                    HStack(spacing: 0) {
                        Text("\(period) \(LedgerFormat.progress(progress, kind: item.trackingKind))\(suffix)")
                            .foregroundStyle(RoseInkTheme.textSecondary)
                        if let running {
                            let status = running.title == "健身" ? "健身中" : "进行中"
                            let elapsed = max(0, Int(now.timeIntervalSince(running.start)))
                            Text(" · \(status) \(LedgerFormat.shortDuration(elapsed / 60 * 60))")
                                .foregroundStyle(RoseInkTheme.accent)
                        }
                    }
                    .font(.system(size: 14)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75)
                    ActionProgressTrack(progress: progress, kind: item.trackingKind, shimmer: shimmeringActionId == item.id)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看行动详情")

            if running == nil && !canCheckIn && item.trackingKind == .duration && allowCheckIn {
                Spacer().frame(width: 44)
            }
            if running != nil || canCheckIn {
                workoutButton(running: running != nil, title: item.title) {
                    if let running { workoutToFinish = running }
                    else {
                        do { try workout.start(item) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                .disabled(workout.active != nil && running == nil)
            }
            if item.trackingKind == .check || canCheckIn || (item.trackingKind == .duration && allowCheckIn) {
                let checked = item.trackingKind == .check ? item.isCompleted : checkedIn
                let popped = poppedActionId == item.id
                Button {
                    switch item.trackingKind {
                    case .duration: startFocus(item, nil, "")
                    case .count: changeCheckIn(item, checkedIn: !checkedIn)
                    case .check: toggle(item)
                    }
                } label: {
                    Group {
                        if item.trackingKind == .duration { Image(systemName: "play.fill") }
                        else if checked { Image(systemName: "checkmark") }
                        else if item.trackingKind == .count { Text("+1") }
                        else { Image(systemName: "circle") }
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(RoseInkTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(RoseInkTheme.accentSoft, in: Circle())
                    .scaleEffect(popped && !reduceMotion ? 1.16 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.55), value: popped)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionLabel(for: item, checked: checked))
            }
        }
        .frame(minHeight: 68)
        .contextMenu {
            if item.trackingKind == .duration && allowCheckIn && timer.snapshot == nil {
                focusMenu(for: item)
                Divider()
            }
            Button { toggle(item) } label: {
                Label(item.isCompleted ? "取消完成" : "完成", systemImage: "checkmark")
            }
            Button { postpone(item, facts: facts) } label: {
                Label("顺延", systemImage: "arrow.right")
            }
            Button { editor = .action(item, item.scope) } label: {
                Label("编辑", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) { pendingDelete = item } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    @ViewBuilder private func focusMenu(for item: ActionItem) -> some View {
        if let recent = FocusShortcut.latest(for: item, actions: items, sessions: sessions) {
            Button("继续上次：\(recent.label)", systemImage: "arrow.clockwise") {
                startFocus(item, recent.subject, recent.note)
            }
            Divider()
        }
        let owner = SubjectStore.ownerKey(for: item.title)
        ForEach(subjectStore.subjects(for: owner)) { subject in
            Button(subject.name) { startFocus(item, subject.name, "") }
        }
        Button("不指定\(owner == "学习" ? "学科" : "子分类")") { startFocus(item, nil, "") }
    }

    private func workoutButton(running: Bool, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: running ? "stop.fill" : "play.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(running ? RoseInkTheme.onAccent : RoseInkTheme.accent)
                .frame(width: 38, height: 38)
                .background(running ? RoseInkTheme.accent : RoseInkTheme.accentSoft, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(running ? "结束\(title)" : "开始\(title)")
        .opacity(workout.active != nil && !running ? 0.5 : 1)
    }

    private func actionLabel(for item: ActionItem, checked: Bool) -> String {
        switch item.trackingKind {
        case .duration: return "打开计时：\(item.title)"
        case .count: return checked ? "取消今日打卡" : "为\(item.title)打卡一次"
        case .check: return checked ? "标记未完成" : "完成行动"
        }
    }

    private func toggle(_ item: ActionItem) {
        let becomingComplete = !item.isCompleted
        item.isCompleted.toggle()
        persist {
            if !(becomingComplete && preferences.goalCompletionFeedback) {
                feedback += 1
            }
        }
    }

    private func changeCheckIn(_ item: ActionItem, checkedIn: Bool) {
        do {
            if try DailyCheckInStore.set(checkedIn, for: item, on: .now, in: context) {
                if !(checkedIn && preferences.goalCompletionFeedback) {
                    feedback += 1
                }
                if !checkedIn { Task { calendarSync.pushPending(in: context) } }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func postpone(_ item: ActionItem, facts: [SessionFact]) {
        if item.scope == .today {
            let source = item.scheduledDay ?? .now
            let tomorrow = weeks.day(source, shiftedBy: 1)
            let key = weeks.key(for: tomorrow)
            if key == item.weekKey && item.progress(with: facts).value == 0 && !item.isCompleted {
                item.scheduledDay = tomorrow
                if let start = item.scheduledStart, let end = item.scheduledEnd, item.hasSchedule {
                    item.scheduledStart = weeks.day(start, shiftedBy: 1)
                    item.scheduledEnd = weeks.day(end, shiftedBy: 1)
                    calendarSync.markPlanChange(item, in: context)
                }
                persist { Task { calendarSync.pushPending(in: context) } }
            } else if !items.contains(where: {
                $0.rolledFromId == item.id && $0.scheduledDay == tomorrow
            }) {
                let copy = LedgerStore.clone(item, assignedTo: key, day: tomorrow, in: context)
                copy.rolledFromId = item.id
                persist {}
            }
        } else {
            let selectedWeek = weeks.week(.now, shiftedBy: weekOffset)
            do { _ = try LedgerStore.rollForward([item], facts: facts, weekOf: selectedWeek, in: context) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func archiveFromWeek(_ item: ActionItem) {
        calendarSync.queueDeletion(of: item, in: context)
        item.isArchived = true
        item.hasSchedule = false
        item.calendarEventIdentifier = nil
        item.calendarLookupStart = nil
        item.calendarSyncStatusRaw = "none"
        persist { Task { calendarSync.pushPending(in: context) } }
    }

    private func disableTemplateAndRemove(_ item: ActionItem) {
        calendarSync.queueDeletion(of: item, in: context)
        if let templateId = item.weeklyTemplateId,
           let template = templates.first(where: { $0.id == templateId }) {
            context.delete(template)
        }
        item.weeklyTemplateId = nil
        item.isArchived = true
        item.hasSchedule = false
        item.calendarEventIdentifier = nil
        item.calendarLookupStart = nil
        item.calendarSyncStatusRaw = "none"
        persist { Task { calendarSync.pushPending(in: context) } }
    }

    private func deleteNonTemplate(_ item: ActionItem) {
        calendarSync.queueDeletion(of: item, in: context)
        context.delete(item)
        persist { Task { calendarSync.pushPending(in: context) } }
    }

    private func todayCompletionDigest(facts: [SessionFact]) -> String {
        let now = Date.now
        let snap = computeTodaySnapshot(now: now, facts: facts)
        let parts = snap.today.map { item in
            let state = snap.states[item.id] ?? (false, false)
            return "\(item.id.uuidString):\(state.daily ? 1 : 0):\(state.weekly ? 1 : 0)"
        }
        return "\(snap.total)|\(snap.allComplete ? 1 : 0)|\(parts.joined(separator: ","))"
    }

    private func computeTodaySnapshot(now: Date, facts: [SessionFact]) -> (today: [ActionItem], states: [UUID: (daily: Bool, weekly: Bool)], completed: Int, total: Int, allComplete: Bool) {
        let key = weeks.key(for: now)
        let required = items.filter { MilestoneFeedbackEvaluator.countsTowardToday($0, on: now, weeks: weeks) }
        let requiredIDs = Set(required.map(\.id))
        let today = items.filter {
            requiredIDs.contains($0.id) || (!$0.isArchived && $0.weekKey == key && $0.scope == .week)
        }
        let checkedIn = checkedInActions(on: now)
        var states: [UUID: (daily: Bool, weekly: Bool)] = [:]
        var completedCount = 0
        for item in today {
            let daily = item.trackingKind == .count ? checkedIn.contains(item.id) : item.dailyProgress(on: now, with: facts).complete
            let weekly = item.progress(with: facts).complete
            states[item.id] = (daily, weekly)
            if daily && requiredIDs.contains(item.id) { completedCount += 1 }
        }
        let allComplete = !required.isEmpty && completedCount == required.count
        return (today, states, completedCount, required.count, allComplete)
    }

    private func seedCompletionBaseline(facts: [SessionFact]) {
        let snap = computeTodaySnapshot(now: .now, facts: facts)
        lastStates = snap.states
        lastAllTodayComplete = snap.allComplete
        didSeedStates = true
    }

    private func evaluateTodayTransitions(facts: [SessionFact]) {
        let now = Date.now
        let snap = computeTodaySnapshot(now: now, facts: facts)
        guard didSeedStates else {
            lastStates = snap.states
            lastAllTodayComplete = snap.allComplete
            didSeedStates = true
            return
        }
        var firedEvent: CompletionFeedbackEvent = .none
        var firedActionId: UUID?
        for item in snap.today {
            guard let prev = lastStates[item.id], let curr = snap.states[item.id] else { continue }
            let event = MilestoneFeedbackEvaluator.evaluateCompletion(
                wasTaskComplete: prev.daily,
                isTaskComplete: curr.daily,
                taskKind: item.trackingKind,
                wasWeeklyComplete: prev.weekly,
                isWeeklyComplete: curr.weekly,
                wasAllTodayComplete: lastAllTodayComplete,
                isAllTodayComplete: snap.allComplete,
                todayTotal: snap.total,
                feedbackEnabled: preferences.goalCompletionFeedback,
                date: now,
                celebrationStore: celebrationStore,
                calendar: weeks.calendar
            )
            if event == .allTodayComplete {
                firedEvent = .allTodayComplete
                firedActionId = item.id
                break
            } else if case .singleTask = event, firedEvent == .none {
                firedEvent = event
                firedActionId = item.id
            }
        }
        lastStates = snap.states
        lastAllTodayComplete = snap.allComplete

        switch firedEvent {
        case .none:
            break
        case .singleTask:
            successFeedback += 1
            if let id = firedActionId { triggerRowFeedback(for: id) }
        case .allTodayComplete:
            successFeedback += 1
            if let id = firedActionId { triggerRowFeedback(for: id) }
            triggerAllTodayCelebration()
        }
    }

    private func triggerRowFeedback(for id: UUID) {
        shimmeringActionId = id
        poppedActionId = id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(360))
            if poppedActionId == id { poppedActionId = nil }
            try? await Task.sleep(for: .milliseconds(340))
            if shimmeringActionId == id { shimmeringActionId = nil }
        }
    }

    private func triggerAllTodayCelebration() {
        celebratingAllToday = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(950))
            celebratingAllToday = false
        }
    }

    private func persist(_ success: () -> Void) {
        do { try LedgerStore.save(context); success() }
        catch { self.error = error.localizedDescription }
    }
}

private struct PlanStudyHeadline: View {
    let title: String
    let seconds: Int
    let completed: Int
    let total: Int
    var isTodaySummary: Bool = false
    var celebrating: Bool = false

    private var allTodayDone: Bool {
        isTodaySummary && total > 0 && completed == total
    }

    var body: some View {
        let parts = LedgerFormat.durationParts(seconds, style: .short)
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(RoseInkTheme.textSecondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    duration(parts).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    completion
                }
                VStack(alignment: .leading, spacing: 8) {
                    duration(parts)
                    completion
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func duration(_ parts: [LedgerFormat.DurationPart]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            ForEach(parts, id: \.unit) { part in
                Text("\(part.value)")
                    .font(.system(size: 52, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(RoseInkTheme.heroNumber)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(part.unit)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .fixedSize()
            }
        }
    }

    private var completion: some View {
        Group {
            if allTodayDone {
                Label("今日已完成", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RoseInkTheme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoseInkTheme.accentSoft, in: Capsule())
            } else {
                Text("完成 \(completed)/\(total)")
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(RoseInkTheme.surfaceSubtle, in: Capsule())
            }
        }
        .overlay {
            CompletionSparkleBurst(active: celebrating)
        }
        .fixedSize()
    }
}

private struct ActionProgressTrack: View {
    let progress: ActionProgress
    let kind: TrackingKind
    var shimmer: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fraction = progress.complete ? 1 : max(0, progress.fraction)
        GeometryReader { geometry in
            let segments = max(progress.target, 1)
            let pitch = geometry.size.width / CGFloat(segments)
            if kind == .count && pitch >= 2 {
                let filled = progress.complete ? segments : min(segments, max(0, progress.value))
                let gap = min(4, pitch * 0.3)
                HStack(spacing: gap) {
                    ForEach(0..<segments, id: \.self) { index in
                        Capsule().fill(index < filled ? RoseInkTheme.accent : RoseInkTheme.separator)
                            .frame(maxWidth: .infinity)
                    }
                }
                .overlay { ProgressShimmerOverlay(active: shimmer) }
            } else {
                Capsule().fill(RoseInkTheme.separator)
                    .overlay(alignment: .leading) {
                        Capsule().fill(RoseInkTheme.accent)
                            .frame(width: geometry.size.width * fraction)
                    }
                    .overlay { ProgressShimmerOverlay(active: shimmer) }
            }
        }
        .frame(height: 4)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: fraction)
        .accessibilityHidden(true)
    }
}


private struct WorkoutElapsedLabel: View {
    let title: String
    let elapsed: TimeInterval

    var body: some View {
        let status = title == "健身" ? "健身中" : "进行中"
        Text("\(status) · \(LedgerFormat.duration(max(0, Int(elapsed))))")
            .font(.footnote)
            .foregroundStyle(RoseInkTheme.accent)
    }
}
