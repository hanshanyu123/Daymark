import SwiftData
import SwiftUI

struct ActionEditor: View {
    private enum Cadence: String, CaseIterable, Identifiable {
        case habit = "固定习惯"
        case today = "今日待办"
        var id: Self { self }
    }

    private enum DurationBasis: String, CaseIterable, Identifiable {
        case day = "每天"
        case week = "每周"
        var id: Self { self }
    }

    private enum Field: Hashable { case title, hours, minutes, count, notes }

    let item: ActionItem?
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(CalendarSyncService.self) private var calendarSync
    @Environment(SubjectStore.self) private var subjectStore
    @Query private var existingActions: [ActionItem]
    @Query private var existingTemplates: [WeeklyTemplate]
    @FocusState private var focusedField: Field?
    @State private var title: String
    @State private var notes: String
    @State private var cadence: Cadence
    @State private var kind: TrackingKind
    @State private var durationBasis: DurationBasis
    @State private var amount: Int
    @State private var inTemplate: Bool
    @State private var showMore: Bool
    @State private var schedule: Bool
    @State private var allDay: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var error: String?
    private let weeks = WeekCalculator()

    init(item: ActionItem?, scope: ActionScope, date: Date) {
        self.item = item
        self.date = date
        _title = State(initialValue: item?.title ?? "")
        _notes = State(initialValue: item?.notes ?? "")
        let initialCadence: Cadence = {
            if let item {
                return (item.scope == .week || item.weeklyTemplateId != nil) ? .habit : .today
            }
            return scope == .week ? .habit : .today
        }()
        _cadence = State(initialValue: initialCadence)
        _kind = State(initialValue: item?.trackingKind ?? .duration)
        let basis: DurationBasis = {
            if let item {
                return item.dailyTargetMinutes != nil ? .day : .week
            }
            return initialCadence == .habit ? .day : .week
        }()
        _durationBasis = State(initialValue: basis)
        _amount = State(initialValue: item?.dailyTargetMinutes ?? item?.targetValue ?? 60)
        _inTemplate = State(initialValue: item != nil ? (item?.weeklyTemplateId != nil) : (initialCadence == .habit))
        _showMore = State(initialValue: (item?.notes.isEmpty == false) || (item?.hasSchedule == true))
        _schedule = State(initialValue: item?.hasSchedule ?? false)
        _allDay = State(initialValue: item?.isAllDay ?? false)
        let start = item?.scheduledStart ?? (item?.scheduledDay ?? date).addingTimeInterval(3600)
        _start = State(initialValue: start)
        let storedEnd = item?.scheduledEnd ?? start.addingTimeInterval(3600)
        _end = State(initialValue: item?.isAllDay == true ? WeekCalculator().day(storedEnd, shiftedBy: -1) : storedEnd)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("行动名称（如：背单词、健身）", text: $title)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                    if let activeTitle = duplicateCheck.activeDuplicateTitle {
                        Label("已有同名行动「\(activeTitle)」，不能重复添加", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let archived = duplicateCheck.archivedDuplicate {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("本周已移出列表中已有「\(archived.title)」", systemImage: "arrow.uturn.backward.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Button {
                                restoreArchived(archived)
                            } label: {
                                Text("恢复原有「\(archived.title)」")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(RoseInkTheme.accent)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(RoseInkTheme.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                    }
                    Picker("计划类型", selection: $cadence) {
                        ForEach(Cadence.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)

                Section("追踪目标") {
                    Picker("追踪方式", selection: $kind) {
                        Text("计时").tag(TrackingKind.duration)
                        Text("计次").tag(TrackingKind.count)
                        Text("仅打勾").tag(TrackingKind.check)
                    }
                    .pickerStyle(.segmented)

                    if kind == .duration {
                        durationTargetControls
                    } else if kind == .count {
                        countTargetControls
                    } else {
                        Text("无需设定数值，完成时直接勾选即可。")
                            .font(.footnote)
                            .foregroundStyle(RoseInkTheme.textSecondary)
                    }
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)

                Section {
                    DisclosureGroup("更多选项（备注 / 日程）", isExpanded: $showMore) {
                        TextField("备注（选填）", text: $notes, axis: .vertical)
                            .lineLimit(2...4)
                            .focused($focusedField, equals: .notes)
                        if cadence == .habit {
                            Toggle("每周自动重复", isOn: $inTemplate)
                        }
                        Toggle("安排日程时间", isOn: $schedule)
                        if schedule {
                            Toggle("全天", isOn: $allDay)
                            DatePicker("开始", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                            DatePicker(allDay ? "最后一天" : "结束", selection: $end,
                                       displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                            if !validSchedule {
                                Text("结束时间须晚于开始时间。")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
                .listRowBackground(RoseInkTheme.surfaceRaised)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
            .background(RoseInkTheme.surface)
            .navigationTitle(item == nil ? "新建行动" : "编辑行动")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .fontWeight(.semibold)
                        .disabled(title.ledgerTrimmed.isEmpty || validTarget == nil || !validSchedule || duplicateCheck.isBlocked)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: cadence) { _, newValue in
                inTemplate = (newValue == .habit)
            }
            .onChange(of: kind) { _, value in
                amount = value == .count ? 3 : 60
            }
            .onChange(of: start) { old, new in
                if end < new { end = new.addingTimeInterval(max(3600, end.timeIntervalSince(old))) }
            }
        }
        .ledgerError($error)
    }

    @ViewBuilder private var durationTargetControls: some View {
        if cadence == .habit {
            Picker("周期", selection: $durationBasis) {
                ForEach(DurationBasis.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                presetPill("30 分", selected: amount == 30) { amount = 30; focusedField = nil }
                presetPill("1 小时", selected: amount == 60) { amount = 60; focusedField = nil }
                presetPill("2 小时", selected: amount == 120) { amount = 120; focusedField = nil }
                presetPill("6 小时", selected: amount == 360) { amount = 360; focusedField = nil }
            }
            .padding(.vertical, 2)
        }
        HStack(spacing: 12) {
            Text(cadence == .habit && durationBasis == .day ? "每天时长" : "自定义时长")
                .font(.subheadline)
                .foregroundStyle(RoseInkTheme.textSecondary)
            Spacer()
            HStack(spacing: 4) {
                TextField("0", value: hourComponent, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
                    .focused($focusedField, equals: .hours)
                Text("时")
                    .font(.subheadline)
                    .foregroundStyle(RoseInkTheme.textSecondary)
                TextField("0", value: minuteComponent, format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 44)
                    .focused($focusedField, equals: .minutes)
                Text("分")
                    .font(.subheadline)
                    .foregroundStyle(RoseInkTheme.textSecondary)
            }
            .monospacedDigit()
        }
        if cadence == .habit && durationBasis == .day, let target = validTarget {
            LabeledContent("每周目标", value: LedgerFormat.hoursOrMinutes(target * 60))
                .font(.footnote)
                .foregroundStyle(RoseInkTheme.textSecondary)
        }
    }

    @ViewBuilder private var countTargetControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                presetPill("2 次", selected: amount == 2) { amount = 2; focusedField = nil }
                presetPill("3 次", selected: amount == 3) { amount = 3; focusedField = nil }
                presetPill("5 次", selected: amount == 5) { amount = 5; focusedField = nil }
            }
            .padding(.vertical, 2)
        }
        LabeledContent(cadence == .habit ? "每周目标次数" : "目标次数") {
            TextField("次数", value: $amount, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focusedField, equals: .count)
        }
        .monospacedDigit()
    }

    private func presetPill(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? RoseInkTheme.onAccent : RoseInkTheme.accent)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(selected ? RoseInkTheme.accent : RoseInkTheme.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var targetWeekKey: String {
        let assignment = item?.scheduledDay ?? item.flatMap { weeks.start(of: $0.weekKey) } ?? date
        return item?.weekKey ?? weeks.key(for: assignment)
    }

    private var duplicateCheck: ActionDuplicateResult {
        ActionPlanCoordinator.checkDuplicates(
            title: title,
            editingItem: item,
            targetWeekKey: targetWeekKey,
            inTemplate: inTemplate && effectiveScope == .week,
            actions: existingActions,
            templates: existingTemplates
        )
    }

    private func restoreArchived(_ archived: ActionItem) {
        focusedField = nil
        archived.isArchived = false
        do {
            try LedgerStore.save(context)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var effectiveScope: ActionScope {
        cadence == .habit ? .week : .today
    }

    private var isDailyDuration: Bool {
        kind == .duration && cadence == .habit && durationBasis == .day
    }

    private var validTarget: Int? {
        if kind == .check { return 1 }
        guard (1...100_000).contains(amount) else { return nil }
        return amount * (isDailyDuration ? 7 : 1)
    }

    private var hourComponent: Binding<Int> {
        Binding(get: { amount / 60 }, set: { value in
            guard (0...1_666).contains(value) else { return }
            amount = value * 60 + amount % 60
        })
    }

    private var minuteComponent: Binding<Int> {
        Binding(get: { amount % 60 }, set: { value in
            guard (0..<60).contains(value) else { return }
            amount = (amount / 60) * 60 + value
        })
    }

    private var validSchedule: Bool {
        !schedule || (allDay ? weeks.calendar.startOfDay(for: end) >= weeks.calendar.startOfDay(for: start) : end > start)
    }

    private func save() {
        focusedField = nil
        guard let target = validTarget, !duplicateCheck.isBlocked else { return }
        let previousTitle = item?.title.ledgerTrimmed
        let newStart = schedule ? (allDay ? weeks.calendar.startOfDay(for: start) : start) : nil
        let newEnd = schedule ? (allDay ? weeks.day(weeks.calendar.startOfDay(for: end), shiftedBy: 1) : end) : nil
        let assignment = item?.scheduledDay ?? item.flatMap { weeks.start(of: $0.weekKey) } ?? date
        let key = item?.weekKey ?? weeks.key(for: assignment)
        let row = item ?? ActionItem(title: "", scope: effectiveScope, weekKey: key)
        if item == nil { context.insert(row) }
        row.title = title.ledgerTrimmed
        row.notes = notes.ledgerTrimmed
        if item == nil {
            row.categoryName = ""
            row.colorToken = ColorToken.pink.rawValue
        }
        row.scopeRaw = effectiveScope.rawValue
        row.scheduledDay = effectiveScope == .today ? weeks.calendar.startOfDay(for: assignment) : nil
        row.trackingKindRaw = kind.rawValue
        row.targetValue = target
        row.dailyTargetMinutes = isDailyDuration ? target / 7 : nil
        row.hasSchedule = schedule
        row.isAllDay = schedule && allDay
        row.scheduledStart = newStart
        row.scheduledEnd = newEnd
        calendarSync.markPlanChange(row, in: context)
        do {
            let templates = try context.fetch(FetchDescriptor<WeeklyTemplate>())
            let existing = templates.first { $0.id == row.weeklyTemplateId }
            if inTemplate && effectiveScope == .week {
                let template = existing ?? WeeklyTemplate(title: row.title, categoryName: row.categoryName,
                                                          kind: kind, target: target, sortOrder: row.sortOrder)
                if existing == nil { context.insert(template) }
                template.title = row.title
                template.categoryName = row.categoryName
                template.colorToken = row.colorToken
                template.trackingKindRaw = kind.rawValue
                template.targetValue = target
                template.dailyTargetMinutes = row.dailyTargetMinutes
                template.notes = row.notes
                template.goalId = row.goal?.id
                template.isSample = row.isSample
                row.weeklyTemplateId = template.id
            } else if let existing {
                context.delete(existing)
                row.weeklyTemplateId = nil
            }
            try LedgerStore.save(context)
            if let previousTitle, !previousTitle.isEmpty {
                subjectStore.migrateOwner(from: previousTitle, to: row.title)
            }
            dismiss()
            Task { calendarSync.pushPending(in: context) }
        } catch { context.rollback(); self.error = error.localizedDescription }
    }
}
