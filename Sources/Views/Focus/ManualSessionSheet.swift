import SwiftData
import SwiftUI

struct ManualSessionSheet: View {
    let session: StudySession?
    let confirmation: TimerManager.SaveConfirmation?
    private var snapshot: ActiveTimerSnapshot? { confirmation?.snapshot }
    private let defaultsToStudy: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(TimerManager.self) private var timer
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(FocusPreferences.self) private var preferences
    @Query(sort: \ActionItem.sortOrder) private var actions: [ActionItem]
    @Query(sort: \StudySession.startedAt, order: .reverse) private var history: [StudySession]
    @FocusState private var focusedField: Field?
    @State private var summary: String
    @State private var classification: SessionCategoryDraft
    @State private var start: Date
    @State private var end: Date
    @State private var actionId: UUID?
    @State private var didApplyDefaultAction = false
    @State private var sync: Bool
    @State private var showAddSubject = false
    @State private var newSubjectName = ""
    @State private var error: String?

    private enum Field: Hashable { case summary, category }

    init(session: StudySession? = nil, confirmation: TimerManager.SaveConfirmation? = nil, action: ActionItem? = nil, sync: Bool) {
        self.session = session
        self.confirmation = confirmation
        let snapshot = confirmation?.snapshot
        defaultsToStudy = session == nil && action == nil && snapshot?.linkedActionItemId == nil
        let weeks = WeekCalculator()
        let now = Date.now
        let assignedDay = action?.scheduledDay ?? action.flatMap { weeks.start(of: $0.weekKey) }
        let defaultEnd: Date
        if let action, let assignedDay, action.weekKey != weeks.key(for: now), assignedDay < now {
            defaultEnd = min(now, assignedDay.addingTimeInterval(18 * 3600))
        } else {
            defaultEnd = now
        }
        let end = session?.endedAt ?? snapshot?.recordEndedAt ?? defaultEnd
        _end = State(initialValue: end)
        _start = State(initialValue: session?.startedAt ?? snapshot?.startedAt ?? end.addingTimeInterval(-3600))
        _summary = State(initialValue: session?.summary ?? snapshot?.draftNote ?? "")
        _classification = State(initialValue: SessionCategoryDraft(
            original: snapshot?.linkedActionItemId == nil ? session?.categoryName : snapshot?.categoryName,
            initialCategory: session?.categoryName ?? snapshot?.categoryName ?? action?.categoryName ?? "",
            base: action?.categoryName
        ))
        _actionId = State(initialValue: session?.actionItemId ?? snapshot?.linkedActionItemId ?? action?.id)
        _sync = State(initialValue: session.map { $0.calendarSyncStatusRaw != "none" } ?? sync)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if snapshot != nil || displayedSegments.count > 1 {
                        LabeledContent(LedgerFormat.range(start, end), value: LedgerFormat.hoursOrMinutes(duration))
                        if displayedSegments.count > 1 {
                            DisclosureGroup("含 \(displayedSegments.count) 段") {
                                ForEach(Array(displayedSegments.enumerated()), id: \.offset) { index, part in
                                    LabeledContent("第 \(index + 1) 段", value: LedgerFormat.range(part.start, part.end))
                                }
                            }
                        }
                    } else {
                        DatePicker(isPointCheckIn ? "打卡时间" : "开始", selection: $start, in: ...Date.now)
                        if !isPointCheckIn {
                            DatePicker("结束", selection: $end, in: ...Date.now)
                            LabeledContent(isTimedWorkout ? "训练时长" : "学习时长",
                                           value: isTimedWorkout ? LedgerFormat.workoutDuration(from: start, to: end) : LedgerFormat.hoursOrMinutes(duration))
                            if isManualEntry { durationPresets }
                        }
                    }
                }
                Section("刚才干了什么？") {
                    TextField("添加备注（选填）", text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                        .focused($focusedField, equals: .summary)
                    if !recentNotes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("最近写过的内容").font(.caption).foregroundStyle(.secondary)
                            ScrollView(.horizontal) {
                                HStack {
                                    ForEach(recentNotes, id: \.self) { note in
                                        Button {
                                            summary = note
                                        } label: {
                                            Text(note).lineLimit(1).frame(maxWidth: 185)
                                        }
                                        .buttonStyle(.bordered)
                                        .buttonBorderShape(.capsule)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }.padding(.vertical, 4)
                    }
                }
                Section("归类到任务 / 学科") {
                    Picker("任务", selection: $actionId) {
                        Text("仅按学科 / 分类记录").tag(nil as UUID?)
                        if let actionId, !actions.contains(where: { $0.id == actionId }) {
                            Text("原关联任务").tag(Optional(actionId))
                        }
                        ForEach(availableActions) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if !isPointCheckIn && !isTimedWorkout {
                        subjectSelectorRow
                    }
                    if selectedAction == nil && classification.subject.isEmpty {
                        TextField("自定义分类（选填）", text: Binding(
                            get: { classification.customCategory }, set: { classification.setCustomCategory($0) }
                        ))
                            .focused($focusedField, equals: .category)
                            .submitLabel(.done)
                            .onSubmit { focusedField = nil }
                    }
                }
                Toggle("同步到 iOS 日历", isOn: $sync)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(snapshot != nil ? "保存计时" : session == nil ? "补录时长" : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).disabled(!isPointCheckIn && !isTimedWorkout && duration < 1)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                        .fontWeight(.semibold)
                }
            }
            .alert("新建\(tagNoun)", isPresented: $showAddSubject) {
                TextField(ownerKey == "学习" ? "如：专业课、数据结构与算法" : "如：背单词、听力", text: $newSubjectName)
                Button("取消", role: .cancel) { newSubjectName = "" }
                Button("添加") {
                    switch subjectStore.add(name: newSubjectName, for: ownerKey) {
                    case .success(let created):
                        classification.select(created.name)
                    case .failure(let err) where err != .empty:
                        self.error = err.localizedDescription
                    case .failure:
                        break
                    }
                    newSubjectName = ""
                }
            }
        }
        .task {
            if !didApplyDefaultAction {
                didApplyDefaultAction = true
                if let snapshot {
                    actionId = timer.attributedAction(for: snapshot, in: actions)?.id
                } else if defaultsToStudy, actionId == nil {
                    actionId = DefaultTaskLinker.defaultStudyAction(for: start, in: actions,
                                                                   preferredTarget: preferences.defaultFreeTimerTarget)?.id
                }
            }
            reconcileSelectedSubject()
        }
        .onChange(of: actionId) { _, _ in
            if let snapshot, snapshot.linkedActionItemId != nil {
                if actionId != timer.attributedAction(for: snapshot, in: actions)?.id {
                    classification.changeAction()
                }
            } else if session != nil {
                classification.changeAction()
            }
            reconcileSelectedSubject()
        }
        .onChange(of: start) { _, _ in
            guard isManualEntry else { return }
            var timing = ManualSessionTiming(start: start, end: end)
            timing.correctStartChange(now: .now)
            end = timing.end
            start = timing.start
        }
        .onChange(of: end) { _, _ in
            guard isManualEntry else { return }
            var timing = ManualSessionTiming(start: start, end: end)
            timing.correctEndChange()
            start = timing.start
        }
        .ledgerError($error)
    }

    private var displayedSegments: [FocusSegment] { snapshot?.segments ?? session?.focusSegments ?? [] }

    private var isManualEntry: Bool { session == nil && snapshot == nil }

    private var ownerKey: String { SubjectStore.ownerKey(for: selectedAction?.title) }
    private var tagNoun: String { ownerKey == "学习" ? "学科" : "子分类" }
    private var scopedSubjects: [SubjectItem] { subjectStore.subjects(for: ownerKey) }

    private func reconcileSelectedSubject() {
        classification.reconcile(base: selectedAction?.categoryName, subjects: scopedSubjects)
    }

    private var subjectSelectorRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tagNoun)
                .font(.subheadline)
                .foregroundStyle(RoseInkTheme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    subjectChip(title: "不指定", selected: classification.subject.isEmpty) {
                        classification.select("")
                    }
                    if classification.showsOriginalSubject(in: scopedSubjects) {
                        subjectChip(title: "原分类 · \(classification.subject)", selected: true) {}
                    }
                    ForEach(scopedSubjects) { subject in
                        let isSelected = classification.subject.compare(subject.name, options: .caseInsensitive) == .orderedSame
                        subjectChip(title: subject.name, selected: isSelected) {
                            classification.select(subject.name)
                        }
                    }
                    Button {
                        newSubjectName = ""
                        showAddSubject = true
                    } label: {
                        Label("新建\(tagNoun)", systemImage: "plus")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(RoseInkTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(RoseInkTheme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func subjectChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? RoseInkTheme.onAccent : RoseInkTheme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(selected ? RoseInkTheme.accent : RoseInkTheme.surfaceSubtle, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var durationPresets: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach([30, 60, 90, 120], id: \.self) { minutes in
                    Button(LedgerFormat.shortDuration(minutes * 60)) {
                        var timing = ManualSessionTiming(start: start, end: end)
                        timing.setDuration(minutes: minutes)
                        start = timing.start
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .font(.footnote)
                    .fixedSize()
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var isTimedWorkout: Bool { session?.isTimedWorkout == true }
    private var isPointCheckIn: Bool { (session?.countDelta ?? 0) > 0 && (session?.durationSeconds ?? 0) == 0 && !isTimedWorkout }
    private var isCheckIn: Bool { (session?.countDelta ?? 0) > 0 && (session?.durationSeconds ?? 0) == 0 }

    private var selectedAction: ActionItem? {
        if let snapshot, !didApplyDefaultAction { return timer.attributedAction(for: snapshot, in: actions) }
        return actions.first { $0.id == actionId }
    }

    private var availableActions: [ActionItem] {
        let weeks = WeekCalculator()
        let sessionWeek = weeks.key(for: start)
        let currentWeek = weeks.key(for: .now)
        return actions.filter { item in
            item.id == actionId || (!item.isArchived &&
                (item.weekKey == sessionWeek || (snapshot != nil && item.weekKey == currentWeek)))
        }
    }

    private var recentNotes: [String] {
        Self.extractRecentNotes(from: history.map(\.summary))
    }

    static func extractRecentNotes(from summaries: [String], limit: Int = 8) -> [String] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for raw in summaries {
            let note = raw.ledgerTrimmed
            guard !note.isEmpty, seen.insert(note).inserted else { continue }
            result.append(note)
            if result.count >= limit { break }
        }
        return result
    }

    private var duration: Int {
        if isCheckIn || isTimedWorkout { return 0 }
        if let snapshot { return Int(snapshot.accumulatedSeconds) }
        let interval = max(0, Int(end.timeIntervalSince(start)))
        guard let session else { return interval }
        if session.startedAt == start && session.endedAt == end { return session.durationSeconds }
        let paused = session.sourceRaw == "timer" ? max(0, Int(session.endedAt.timeIntervalSince(session.startedAt)) - session.durationSeconds) : 0
        return max(0, interval - paused)
    }

    private func save() {
        if let confirmation, !timer.canSave(confirmation) {
            error = "计时状态已改变，请关闭此表单并重新确认本次记录。"
            return
        }
        guard !isTimedWorkout || end > start else {
            error = "训练结束时间须晚于开始时间。"
            return
        }
        let link = DefaultTaskLinker.recordLink(for: session, selectedID: actionId, on: start, in: actions)
        let action = link.action
        if let session, isCheckIn, let action,
           action.id != session.actionItemId || !Calendar.current.isDate(start, inSameDayAs: session.startedAt) {
            do {
                if try DailyCheckInStore.hasCheckIn(for: action.id, on: start, in: context) {
                    error = "该任务在这一天已打卡，请改选日期或任务。"
                    return
                }
            } catch {
                self.error = error.localizedDescription
                return
            }
        }
        let group = classification.category(base: action?.categoryName)
        let retainDetails = link.keepsOriginal || (session.map { $0.actionItemId == actionId && $0.categoryName == group } ?? false)
        let label = action?.title ?? (retainDetails ? session?.title ?? snapshot?.title : nil)
            ?? snapshot?.customFreeTitle ?? (group.isEmpty ? (snapshot == nil ? "学习记录" : ActiveTimerSnapshot.defaultTitle) : group)
        let color = action?.colorToken ?? (retainDetails ? session?.colorToken ?? snapshot?.colorToken : nil)
            ?? LedgerCategory.color(for: group).rawValue
        let seconds = duration
        let record = session ?? StudySession(id: snapshot?.id ?? UUID(), title: label, summary: "",
                                             categoryName: group, startedAt: start, endedAt: end,
                                             durationSeconds: seconds, source: snapshot == nil ? .manual : .timer)
        if let snapshot {
            do {
                try record.storeRawSegments(snapshot.segments, splitThresholdMinutes: preferences.calendarSplitThresholdMinutes)
            } catch {
                self.error = error.localizedDescription
                return
            }
        } else if record.startedAt != start || record.endedAt != end {
            record.segmentsJSON = ""
        }
        if session == nil { context.insert(record) }
        if !sync { calendar.queueDeletion(of: record, in: context) }
        record.title = label
        record.summary = snapshot?.resolvedNote(summary, assignedToTask: action != nil) ?? summary.ledgerTrimmed
        record.categoryName = group
        record.colorToken = color
        record.startedAt = start
        record.endedAt = isPointCheckIn ? start : max(start, end)
        record.durationSeconds = seconds
        record.weekKey = link.weekKey
        record.actionItemId = link.actionID
        record.goalId = link.goalID
        if !sync {
            record.clearCalendarBindings()
        }
        record.calendarSyncStatusRaw = sync ? "pending" : "none"
        do {
            try LedgerStore.save(context)
            if let confirmation { timer.completeSave(confirmation) }
            dismiss()
            Task { calendar.pushPending(in: context) }
        } catch { self.error = error.localizedDescription }
    }
}


struct SessionCategoryDraft {
    private var original: String?
    private(set) var subject: String
    private(set) var customCategory: String

    init(original: String?, initialCategory: String, base: String?) {
        self.original = original
        self.customCategory = initialCategory
        subject = initialCategory.ledgerTrimmed == base?.ledgerTrimmed ? "" : initialCategory.ledgerTrimmed
    }

    mutating func reconcile(base: String?, subjects: [SubjectItem]) {
        if let original {
            subject = original.ledgerTrimmed == base?.ledgerTrimmed ? "" : original.ledgerTrimmed
        } else if base != nil, !containsSubject(in: subjects) {
            subject = ""
        }
    }

    func showsOriginalSubject(in subjects: [SubjectItem]) -> Bool {
        original != nil && !subject.isEmpty && !containsSubject(in: subjects)
    }

    mutating func select(_ subject: String) {
        original = nil
        self.subject = subject
        customCategory = ""
    }

    mutating func changeAction() { select("") }

    mutating func setCustomCategory(_ name: String) {
        select("")
        customCategory = name
    }

    func category(base: String?) -> String {
        original ?? (subject.isEmpty ? (base ?? customCategory.ledgerTrimmed) : subject)
    }

    private func containsSubject(in subjects: [SubjectItem]) -> Bool {
        subjects.contains { $0.name.compare(subject, options: .caseInsensitive) == .orderedSame }
    }
}
