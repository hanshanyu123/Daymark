import SwiftData
import SwiftUI
import UIKit

struct FocusSessionView: View {
    let standbyAction: ActionItem?
    var standbySubject: String? = nil
    var standbyNote = ""
    @State private var backdate: FocusStart?
    @State private var customTime = Date.now
    @State private var customLimit = Date.now
    @State private var showingCustomTime = false
    @Environment(TimerManager.self) private var timer
    @Environment(CalendarSyncService.self) private var calendar
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(FocusPreferences.self) private var preferences
    @Environment(\.modelContext) private var context
    @Query private var actions: [ActionItem]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @FocusState private var focus: Field?
    @State private var editingTitle = false
    @State private var title = ""
    @State private var selectedSubject = ""
    @State private var note = ""
    @State private var draft: TimerManager.SaveConfirmation?
    @State private var pendingSubject: SubjectSelection?
    @State private var error: String?

    private struct SubjectSelection {
        let name: String
        let category: String
        let sessionID: UUID
    }
    @State private var reachedFinishThreshold: Date?
    @State private var keepAwake = false
    @State private var discard = false

    private enum Field: Hashable { case title, note }

    var body: some View {
        let snapshot = timer.snapshot
        let isFree = snapshot.map { $0.linkedActionItemId == nil } ?? (standbyAction == nil)
        let ownerKey = SubjectStore.ownerKey(for: attributedAction?.title ?? (isFree ? nil : snapshot?.title))
        let scopedSubjects = subjectStore.subjects(for: ownerKey)
        let tagNoun = ownerKey == "学习" ? "学科" : "子分类"
        let silkState: FocusRibbonView.Mode = snapshot.map { $0.isPaused ? .paused : .running } ?? .standby
        VStack(spacing: 0) {
            HStack {
                Button {
                    commitTitle()
                    dismiss()
                } label: {
                    toolbarIcon(snapshot == nil ? "xmark" : "chevron.down")
                }
                .accessibilityLabel(snapshot == nil ? "关闭" : "收起计时")
                Spacer()
                if snapshot != nil {
                    Menu {
                        Button("放弃本次计时", systemImage: "trash", role: .destructive) { discard = true }
                    } label: { toolbarIcon("ellipsis") }
                    .menuIndicator(.hidden)
                    .accessibilityLabel("更多计时操作")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)

            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: max(16, (geometry.size.height - 180) * 0.33))
                        heading(isFree: isFree, name: snapshot?.title ?? standbyAction?.title ?? ActiveTimerSnapshot.defaultTitle)
                            .frame(minHeight: 44)
                        if !scopedSubjects.isEmpty || !selectedSubject.isEmpty {
                            subjectPickerPill(subjects: scopedSubjects, noun: tagNoun)
                                .padding(.top, 2)
                                .padding(.bottom, 4)
                        }
                        if let snapshot, let running = snapshot.runningSince {
                            let origin = running.addingTimeInterval(-snapshot.accumulatedSeconds)
                            TimelineView(.periodic(from: origin, by: preferences.hideSeconds ? 60 : 1)) { timeline in
                                clock(Int(snapshot.elapsed(at: timeline.date)))
                            }
                        } else if snapshot == nil, let backdate {
                            TimelineView(.periodic(from: backdate.date, by: 1)) { timeline in
                                clock(Int(timeline.date.timeIntervalSince(backdate.date)))
                            }
                        } else {
                            clock(Int(snapshot?.accumulatedSeconds ?? 0))
                        }
                        if snapshot == nil { startTimeMenu }
                        if snapshot?.isPaused == true {
                            Label("已暂停", systemImage: "pause.fill")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(RoseInkTheme.textSecondary)
                        }
                        if !isFree {
                            TextField("点击填写正在干什么…", text: $note)
                                .font(.subheadline).foregroundStyle(RoseInkTheme.textPrimary)
                                .multilineTextAlignment(.center).focused($focus, equals: .note)
                                .submitLabel(.done).onSubmit { focus = nil }
                                .padding(.top, 8)
                        }

                        Spacer(minLength: 28)
                        VStack(spacing: 15) {
                            controls(snapshot)
                            Toggle("保持屏幕常亮", isOn: $keepAwake)
                                .font(.footnote).foregroundStyle(RoseInkTheme.textPrimary)
                                .padding(.horizontal, 4)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 22)
                    .frame(minHeight: geometry.size.height)
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background {
            FocusRibbonView(state: silkState)
                .ignoresSafeArea()
        }
        .task(id: finishThreshold) {
            guard let threshold = finishThreshold else { return }
            let wait = threshold.timeIntervalSinceNow
            if wait > 0 {
                do { try await Task.sleep(for: .seconds(wait)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            reachedFinishThreshold = threshold
        }
        .onAppear {
            if let snapshot {
                title = snapshot.customFreeTitle ?? ""
                note = snapshot.draftNote
                let trimmed = snapshot.categoryName.ledgerTrimmed
                let base = attributedAction?.categoryName.ledgerTrimmed ?? ""
                let isSubject = trimmed.caseInsensitiveCompare(base) != .orderedSame
                let inScope = scopedSubjects.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
                selectedSubject = isSubject && (snapshot.linkedActionItemId != nil || inScope) ? trimmed : ""
            } else {
                selectedSubject = standbySubject?.ledgerTrimmed ?? ""
                note = standbyNote
            }
        }
        .onChange(of: focus) { old, new in
            if old == .title && new != .title { commitTitle() }
        }
        .onChange(of: note) { _, value in timer.updateDraft(note: value) }
        .sheet(isPresented: $showingCustomTime) {
            NavigationStack {
                DatePicker("起计时间", selection: $customTime, in: FocusStart.customRange(now: customLimit),
                           displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .navigationTitle("自定义起计时间")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showingCustomTime = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("确定") {
                                backdate = FocusStart.custom(customTime, now: .now)
                                showingCustomTime = false
                            }
                        }
                    }
            }
            .presentationDetents([.height(320), .large])
        }
        .sheet(item: $draft) { confirmation in
            ManualSessionSheet(confirmation: confirmation, sync: calendar.autoRecords)
                .presentationDetents([.medium, .large])
                .onDisappear { timer.cancelSave(confirmation) }
        }
        .confirmationDialog("切换分类", isPresented: Binding(
            get: { pendingSubject != nil }, set: { if !$0 { pendingSubject = nil } }
        ), titleVisibility: .visible, presenting: pendingSubject) { selection in
            Button("保存上一段并切换") { splitSubject(selection) }
            Button("仅修改当前学科") {
                guard timer.snapshot?.id == selection.sessionID else { return }
                timer.updateDraft(subject: selection.category)
                selectedSubject = selection.name
            }
            Button("取消", role: .cancel) {}
        } message: { selection in
            Text(selection.name.isEmpty ? "切换为不指定分类" : "切换到「\(selection.name)」")
        }
        .ledgerError($error)
        .confirmationDialog("放弃这次计时？", isPresented: $discard, titleVisibility: .visible) {
            Button("放弃计时", role: .destructive) { timer.clear() }
        }
        .onChange(of: keepAwake) { _, value in UIApplication.shared.isIdleTimerDisabled = value && phase == .active }
        .onChange(of: phase) { _, value in
            UIApplication.shared.isIdleTimerDisabled = keepAwake && value == .active
            if value != .active { commitTitle() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(RoseInkTheme.textPrimary)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private var startTimeMenu: some View {
        Menu {
            Button("现在") { backdate = nil }
            ForEach(FocusStart.presets, id: \.self) { minutes in
                Button("\(minutes) 分钟前") { backdate = .preset(minutes, now: .now) }
            }
            Button("自定义起计时间") {
                customLimit = .now
                let range = FocusStart.customRange(now: customLimit)
                customTime = max(range.lowerBound, min(backdate?.date ?? customLimit, range.upperBound))
                showingCustomTime = true
            }
        } label: {
            Label(backdate?.label ?? "起计：现在", systemImage: "clock")
                .font(.footnote.weight(.medium))
                .foregroundStyle(backdate == nil ? RoseInkTheme.textSecondary : RoseInkTheme.accent)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(backdate == nil ? RoseInkTheme.surfaceRaised.opacity(0.65) : RoseInkTheme.accentSoft, in: Capsule())
                .frame(minHeight: 44)
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(backdate?.label ?? "起计：现在")
    }

    private func clock(_ elapsed: Int) -> some View {
        let active = timer.snapshot != nil
        let hidden = active && preferences.hideSeconds
        return Button {
            if active { preferences.hideSeconds.toggle() }
            else { focus = nil }
        } label: {
            Text(LedgerFormat.focusClock(elapsed, hideSeconds: hidden))
                .font(.system(size: hidden ? 48 : 72, weight: .light))
                .foregroundStyle(RoseInkTheme.heroNumber)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                .frame(maxWidth: .infinity, minHeight: 104)
                .contentTransition(.numericText())
                .animation(.easeInOut(duration: 0.22), value: hidden)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(active ? "切换计时显示" : "待开始")
        .accessibilityValue(LedgerFormat.focusClock(elapsed, hideSeconds: hidden))
        .accessibilityHint(active ? (hidden ? "轻点显示秒数" : "轻点隐藏秒数") : "轻点收起键盘")
    }

    @ViewBuilder private func heading(isFree: Bool, name: String) -> some View {
        if isFree && editingTitle {
            TextField("自由计时", text: $title)
                .font(.title3.weight(.medium)).multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .focused($focus, equals: .title)
                .submitLabel(.done)
                .onSubmit { focus = nil; commitTitle() }
                .task { focus = .title }
                .accessibilityLabel("自由计时名称")
        } else if isFree {
            Button {
                editingTitle = true
            } label: {
                Label(title.ledgerTrimmed.isEmpty ? name : title.ledgerTrimmed, systemImage: "pencil")
                    .labelStyle(FocusTitleLabelStyle())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityHint("点按改名")
        } else {
            Text(name).font(.title3.weight(.medium)).multilineTextAlignment(.center)
                .foregroundStyle(RoseInkTheme.textPrimary)
        }
    }

    private var finishThreshold: Date? {
        guard let snapshot = timer.snapshot, snapshot.accumulatedSeconds < 1 else { return nil }
        return snapshot.runningSince?.addingTimeInterval(1 - snapshot.accumulatedSeconds)
    }

    @ViewBuilder private func controls(_ snapshot: ActiveTimerSnapshot?) -> some View {
        if let snapshot {
            let canFinish = snapshot.elapsed(at: .now) >= 1 || finishThreshold.map { $0 == reachedFinishThreshold } == true
            HStack(spacing: 12) {
                Button {
                    commitTitle()
                    focus = nil
                    timer.togglePause()
                } label: {
                    controlLabel(snapshot.isPaused ? "继续" : "暂停",
                                 icon: snapshot.isPaused ? "play.fill" : "pause.fill", primary: true)
                }
                .buttonStyle(.plain)

                Button {
                    commitTitle()
                    focus = nil
                    timer.updateDraft(note: note)
                    draft = timer.beginSave()
                } label: { controlLabel("结束", icon: "stop.fill", primary: false) }
                    .buttonStyle(.plain)
                    .disabled(!canFinish)
                    .opacity(canFinish ? 1 : 0.5)
            }
        } else {
            Button {
                commitTitle()
                focus = nil
                timer.start(action: standbyAction, title: title,
                            subject: selectedSubject.isEmpty ? nil : selectedSubject, draftNote: note,
                            backdate: backdate)
                if timer.snapshot == nil {
                    backdate = nil
                    error = "起计时间已超出可回溯范围，请重新选择。"
                }
            } label: { primaryLabel("开始计时") }
                .buttonStyle(.plain)
        }
    }

    private func subjectPickerPill(subjects: [SubjectItem], noun: String) -> some View {
        Menu {
            Button("不指定\(noun)") {
                selectSubject("")
            }
            ForEach(subjects) { item in
                Button {
                    selectSubject(item.name)
                } label: {
                    if selectedSubject.compare(item.name, options: .caseInsensitive) == .orderedSame {
                        Label(item.name, systemImage: "checkmark")
                    } else {
                        Text(item.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selectedSubject.isEmpty ? "选择\(noun)" : selectedSubject)
                    .font(.footnote.weight(.medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(selectedSubject.isEmpty ? RoseInkTheme.textSecondary : RoseInkTheme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selectedSubject.isEmpty ? RoseInkTheme.surfaceSubtle.opacity(0.85) : RoseInkTheme.accentSoft, in: Capsule())
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(selectedSubject.isEmpty ? "选择\(noun)" : "\(noun)：\(selectedSubject)")
    }

    private var attributedAction: ActionItem? {
        if timer.snapshot == nil, let standbyAction { return standbyAction }
        return timer.attributedAction(for: timer.snapshot, in: actions)
    }

    private func selectSubject(_ name: String) {
        guard let snapshot = timer.snapshot else {
            selectedSubject = name
            return
        }
        let category = name.isEmpty ? (attributedAction?.categoryName ?? "") : name
        switch timer.changeSubject(to: category) {
        case .unchanged, .renamed:
            selectedSubject = name
        case .confirmSplit:
            pendingSubject = SubjectSelection(name: name, category: category, sessionID: snapshot.id)
        }
    }

    private func splitSubject(_ selection: SubjectSelection) {
        do {
            timer.updateDraft(note: note)
            if try timer.splitSubject(to: selection.category, sessionID: selection.sessionID,
                                      sync: calendar.autoRecords, splitThresholdMinutes: preferences.calendarSplitThresholdMinutes,
                                      in: context) {
                selectedSubject = selection.name
                note = ""
                calendar.pushPending(in: context)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func controlLabel(_ title: String, icon: String, primary: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .foregroundStyle(primary ? RoseInkTheme.onAccent : RoseInkTheme.accent)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(primary ? RoseInkTheme.accent : RoseInkTheme.accentSoft, in: Capsule())
    }

    private func primaryLabel(_ label: String) -> some View {
        Text(label)
            .font(.headline)
            .foregroundStyle(RoseInkTheme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 58)
            .padding(.horizontal, 12)
            .background(RoseInkTheme.accent, in: Capsule())
    }

    private func commitTitle() {
        guard editingTitle else { return }
        title = title.ledgerTrimmed
        timer.updateDraft(title: title)
        editingTitle = false
    }
}

private struct FocusTitleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.title.font(.title3.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(RoseInkTheme.textPrimary)
            configuration.icon.font(.footnote).foregroundStyle(RoseInkTheme.textSecondary)
        }
    }
}
