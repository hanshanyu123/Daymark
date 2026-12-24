import SwiftData
import SwiftUI

struct GoalSummaryRow: View {
    let goal: Goal
    let seconds: Int

    var body: some View {
        let completed = goal.milestones.filter(\.isCompleted).count
        let fraction = goal.targetMinutes.map { Double(seconds) / Double(max($0 * 60, 1)) }
            ?? Double(completed) / Double(max(goal.milestones.count, 1))
        VStack(alignment: .leading, spacing: 6) {
            Text(goal.title).font(.headline)
            if !goal.categoryName.isEmpty {
                Label {
                    Text(goal.categoryName)
                } icon: {
                    Image(systemName: "circle.fill").font(.caption2)
                        .foregroundStyle((ColorToken(rawValue: goal.colorToken) ?? .blue).color)
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            if let deadline = goal.deadline {
                let calendar = Calendar.current
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now),
                                                    to: calendar.startOfDay(for: deadline)).day ?? 0
                Text(days < 0 ? "已过截止日 \(-days) 天" : days == 0 ? "今天截止" : "距截止还有 \(days) 天")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, fraction))
                .tint((ColorToken(rawValue: goal.colorToken) ?? .blue).color)
                .accessibilityLabel("目标进度")
            LabeledContent("已投入 \(LedgerFormat.hoursOrMinutes(seconds))", value: "\(completed)/\(goal.milestones.count) 个里程碑")
                .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

struct GoalDetailView: View {
    let goal: Goal
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \StudySession.startedAt, order: .reverse) private var sessions: [StudySession]
    @State private var newMilestone = ""
    @State private var showEditor = false
    @State private var feedback = 0
    @State private var error: String?

    var body: some View {
        let records = sessions.filter { $0.goalId == goal.id }
        List {
            Section {
                GoalSummaryRow(goal: goal, seconds: records.reduce(0) { $0 + $1.durationSeconds })
                if !goal.notes.isEmpty { Text(goal.notes) }
            }
            Section("阶段里程碑") {
                ForEach(goal.milestones.sorted { $0.sortOrder < $1.sortOrder }) { milestone in
                    Button {
                        milestone.isCompleted.toggle()
                        milestone.completedAt = milestone.isCompleted ? .now : nil
                        if save() { feedback += 1 }
                    } label: {
                        Label(milestone.title, systemImage: milestone.isCompleted ? "checkmark.circle.fill" : "circle")
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            context.delete(milestone)
                            _ = save()
                        } label: { Label("删除", systemImage: "trash") }
                    }
                }
                HStack {
                    TextField("新里程碑", text: $newMilestone).onSubmit(addMilestone)
                    Button(action: addMilestone) { Image(systemName: "plus.circle") }
                        .accessibilityLabel("添加里程碑").buttonStyle(.borderless)
                        .disabled(newMilestone.ledgerTrimmed.isEmpty)
                }
            }
            Section("关联行动") {
                let actions = goal.actions.filter { !$0.isArchived }
                    .sorted { $0.createdAt < $1.createdAt }
                if actions.isEmpty { Text("暂无关联行动").foregroundStyle(.secondary) }
                ForEach(actions) { item in
                    LabeledContent(item.title, value: item.weekKey)
                }
            }
            Section("学习记录") {
                if records.isEmpty { Text("暂无学习记录").foregroundStyle(.secondary) }
                ForEach(records) { SessionRow(session: $0, showDate: true) }
            }
            Section {
                Button("归档目标") {
                    goal.isArchived = true
                    if save() { dismiss() }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(goal.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("编辑") { showEditor = true } }
        }
        .sheet(isPresented: $showEditor) { GoalEditor(goal: goal).presentationDetents([.large]) }
        .sensoryFeedback(.success, trigger: feedback)
        .ledgerError($error)
    }

    private func addMilestone() {
        guard !newMilestone.ledgerTrimmed.isEmpty else { return }
        let order = (goal.milestones.map(\.sortOrder).max() ?? -1) + 1
        let item = GoalMilestone(title: newMilestone.ledgerTrimmed, sortOrder: order)
        context.insert(item)
        item.goal = goal
        if save() { newMilestone = "" }
    }

    private func save() -> Bool {
        do { try LedgerStore.save(context); return true }
        catch { self.error = error.localizedDescription; return false }
    }
}

struct GoalEditor: View {
    let goal: Goal?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var title: String
    @State private var notes: String
    @State private var category: String
    @State private var color: ColorToken
    @State private var target: Int
    @State private var hasTarget: Bool
    @State private var deadline: Date
    @State private var hasDeadline: Bool
    @State private var error: String?

    init(goal: Goal? = nil) {
        self.goal = goal
        _title = State(initialValue: goal?.title ?? "")
        _notes = State(initialValue: goal?.notes ?? "")
        _category = State(initialValue: goal?.categoryName ?? "")
        _color = State(initialValue: ColorToken(rawValue: goal?.colorToken ?? "blue") ?? .blue)
        _target = State(initialValue: goal?.targetMinutes ?? 600)
        _hasTarget = State(initialValue: goal?.targetMinutes != nil)
        _deadline = State(initialValue: goal?.deadline ?? .now)
        _hasDeadline = State(initialValue: goal?.deadline != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("目标名称", text: $title)
                    TextField("备注", text: $notes, axis: .vertical)
                    TextField("科目或方向", text: $category)
                    ColorPickerRow(selection: $color)
                }
                Section {
                    Toggle("设置目标时长", isOn: $hasTarget)
                    if hasTarget {
                        LabeledContent("目标分钟") { TextField("分钟", value: $target, format: .number)
                            .multilineTextAlignment(.trailing).keyboardType(.numberPad) }
                    }
                    Toggle("设置截止日期", isOn: $hasDeadline)
                    if hasDeadline { DatePicker("截止日期", selection: $deadline, displayedComponents: .date) }
                }
            }
            .navigationTitle(goal == nil ? "新建长期目标" : "编辑长期目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(title.ledgerTrimmed.isEmpty || (hasTarget && !(1...1_000_000).contains(target)))
                }
            }
        }
        .ledgerError($error)
    }

    private func save() {
        let model = goal ?? Goal(title: "", categoryName: "")
        if goal == nil { context.insert(model) }
        model.title = title.ledgerTrimmed
        model.notes = notes.ledgerTrimmed
        model.categoryName = category.ledgerTrimmed
        model.colorToken = color.rawValue
        model.targetMinutes = hasTarget ? target : nil
        model.deadline = hasDeadline ? deadline : nil
        do { try LedgerStore.save(context); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}
