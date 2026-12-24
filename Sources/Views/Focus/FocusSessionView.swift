import SwiftData
import SwiftUI
import UIKit

struct FocusSessionView: View {
    let standbyAction: ActionItem?
    var standbySubject: String? = nil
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
                        if let snapshot, !snapshot.isPaused {
                            TimelineView(.periodic(from: snapshot.runningSince ?? snapshot.startedAt, by: 1)) { timeline in
                                clock(Int(snapshot.elapsed(at: timeline.date)))
                            }
                        } else {
                            clock(Int(snapshot?.accumulatedSeconds ?? 0))
                        }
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
                            if let snapshot, !snapshot.isPaused {
                                TimelineView(.periodic(from: snapshot.runningSince ?? snapshot.startedAt, by: 1)) { timeline in
                                    controls(snapshot, at: timeline.date)
                                }
                            } else {
                                controls(snapshot, at: .now)
                            }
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
        .onAppear {
            if let snapshot {
                title = snapshot.customFreeTitle ?? ""
                note = snapshot.draftNote
                let trimmed = snapshot.categoryName.ledgerTrimmed
                if scopedSubjects.contains(where: { $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }) {
                    selectedSubject = trimmed
                } else {
                    selectedSubject = ""
                }
                if let standbySubject { selectSubject(standbySubject) }
            } else {
                selectedSubject = standbySubject?.ledgerTrimmed ?? ""
            }
        }
        .onChange(of: focus) { old, new in
            if old == .title && new != .title { commitTitle() }
        }
        .onChange(of: note) { _, value in timer.updateDraft(note: value) }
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

    private func clock(_ elapsed: Int) -> some View {
        Text(LedgerFormat.clock(elapsed))
            .font(.system(size: 72, weight: .light))
            .foregroundStyle(RoseInkTheme.heroNumber)
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity, minHeight: 104)
            .accessibilityLabel(LedgerFormat.duration(elapsed))
            .accessibilityHint(timer.snapshot.map { $0.isPaused ? "已暂停" : "计时中" } ?? "待开始")
            .onTapGesture { focus = nil }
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

    @ViewBuilder private func controls(_ snapshot: ActiveTimerSnapshot?, at date: Date) -> some View {
        if let snapshot {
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
                    .disabled(snapshot.elapsed(at: date) < 1)
                    .opacity(snapshot.elapsed(at: date) < 1 ? 0.5 : 1)
            }
        } else {
            Button {
                commitTitle()
                focus = nil
                timer.start(action: standbyAction, title: title,
                            subject: selectedSubject.isEmpty ? nil : selectedSubject, draftNote: note)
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
