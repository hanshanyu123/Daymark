import SwiftData
import SwiftUI

@MainActor @Observable
final class PlanManagementModel {
    var templateToDelete: WeeklyTemplate?
    var error: String?
}

struct PlanManagementSections: View {
    let weekKey: String
    let model: PlanManagementModel
    let onCreateHabit: () -> Void
    var onEditAction: ((ActionItem) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(SubjectStore.self) private var subjectStore
    @Query(sort: [SortDescriptor(\ActionItem.sortOrder), SortDescriptor(\ActionItem.createdAt)]) private var actions: [ActionItem]
    @Query(sort: \WeeklyTemplate.sortOrder) private var templates: [WeeklyTemplate]
    @Query private var goals: [Goal]

    var body: some View {
        let activeTemplates = templates.filter { !$0.isSample }
        let durationHabits = activeTemplates.filter { $0.trackingKind == .duration }

        Section {
            if activeTemplates.isEmpty {
                Text("还没有每周固定习惯")
                    .font(.subheadline)
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
            } else {
                ForEach(activeTemplates) { template in
                    let status = ActionPlanCoordinator.templateStatus(for: template, weekKey: weekKey, actions: actions)
                    HStack(spacing: 12) {
                        Button {
                            if case .active(let activeAction) = status {
                                onEditAction?(activeAction)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(template.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(RoseInkTheme.textPrimary)
                                Text(templateSummary(template))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(RoseInkTheme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        switch status {
                        case .active:
                            Text("本周进行中")
                                .font(.caption)
                                .foregroundStyle(RoseInkTheme.textSecondary)
                        case .archived(let archivedAction):
                            HStack(spacing: 8) {
                                Text("本周已移出")
                                    .font(.caption)
                                    .foregroundStyle(RoseInkTheme.textSecondary)
                                Button {
                                    restore(archivedAction)
                                } label: {
                                    Text("恢复")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(RoseInkTheme.accent)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background(RoseInkTheme.accentSoft, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        case .missing:
                            Button {
                                addToWeek(template)
                            } label: {
                                Text("加入本周")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(RoseInkTheme.accent)
                                    .padding(.horizontal, 12)
                                    .frame(height: 30)
                                    .background(RoseInkTheme.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            model.templateToDelete = template
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                .onMove { source, destination in
                    do {
                        try ActionPlanCoordinator.reorderTemplates(
                            activeTemplates,
                            fromOffsets: source,
                            toOffset: destination,
                            currentWeekKey: weekKey,
                            actions: actions,
                            in: context
                        )
                    } catch {
                        model.error = error.localizedDescription
                    }
                }
            }
        } header: {
            HStack {
                Text("每周固定习惯")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RoseInkTheme.textSecondary)
                Spacer()
                Button {
                    onCreateHabit()
                } label: {
                    Label("新建习惯", systemImage: "plus")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(RoseInkTheme.accent)
                }
                .buttonStyle(.plain)
            }
            .textCase(nil)
        } footer: {
            if activeTemplates.count > 1 {
                Text("长按拖动可调整习惯在「今天」和「本周」中的显示顺序。")
            }
        }

        Section {
            if durationHabits.isEmpty {
                Text("还没有计时类习惯")
                    .font(.subheadline)
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
            } else {
                ForEach(durationHabits) { habit in
                    let owner = SubjectStore.ownerKey(for: habit.title)
                    let count = subjectStore.subjects(for: owner).count
                    let noun = owner == "学习" ? "学科" : "子分类"
                    NavigationLink {
                        SubTagListView(ownerKey: owner)
                    } label: {
                        HStack {
                            Text(habit.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(RoseInkTheme.textPrimary)
                            Spacer()
                            Text("\(count) 个\(noun)")
                                .font(.subheadline)
                                .foregroundStyle(RoseInkTheme.textSecondary)
                        }
                    }
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                }
            }
        } header: {
            Text("各行动子分类")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RoseInkTheme.textSecondary)
                .textCase(nil)
        }
    }

    private func templateSummary(_ template: WeeklyTemplate) -> String {
        switch template.trackingKind {
        case .duration:
            if let daily = template.dailyTargetMinutes {
                return "每天 \(LedgerFormat.shortDuration(daily * 60)) · 每周 \(LedgerFormat.shortDuration(template.targetValue * 60))"
            }
            return "每周 \(LedgerFormat.shortDuration(template.targetValue * 60))"
        case .count:
            return "每周 \(template.targetValue) 次"
        case .check:
            return "每周勾选一次"
        }
    }

    private func restore(_ item: ActionItem) {
        item.isArchived = false
        do { try LedgerStore.save(context) }
        catch { model.error = error.localizedDescription }
    }

    private func addToWeek(_ template: WeeklyTemplate) {
        let linkedGoal = goals.first { $0.id == template.goalId && !$0.isArchived }
        _ = template.makeAction(weekKey: weekKey, in: context, goal: linkedGoal)
        do { try LedgerStore.save(context) }
        catch { model.error = error.localizedDescription }
    }
}

struct SubTagListView: View {
    let ownerKey: String
    @Environment(SubjectStore.self) private var subjectStore
    @State private var showAdd = false
    @State private var newName = ""
    @State private var renaming: SubjectItem?
    @State private var renameText = ""
    @State private var deleting: SubjectItem?
    @State private var error: String?

    private var noun: String { ownerKey == "学习" ? "学科" : "子分类" }
    private var placeholder: String { ownerKey == "学习" ? "如：专业课、数据结构与算法" : "如：背单词、听力" }

    var body: some View {
        let items = subjectStore.subjects(for: ownerKey)
        List {
            Section {
                if items.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("「\(ownerKey)」还没有\(noun)，添加后仅在「\(ownerKey)」中显示。")
                            .font(.subheadline)
                            .foregroundStyle(RoseInkTheme.textSecondary)
                        Button {
                            newName = ""
                            showAdd = true
                        } label: {
                            Label("添加\(noun)", systemImage: "plus")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(RoseInkTheme.accent)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(RoseInkTheme.accentSoft, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(RoseInkTheme.surfaceRaised)
                } else {
                    ForEach(items) { item in
                        Text(item.name)
                            .font(.body)
                            .foregroundStyle(RoseInkTheme.textPrimary)
                            .listRowBackground(RoseInkTheme.surfaceRaised)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleting = item
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    renameText = item.name
                                    renaming = item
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
            } footer: {
                if items.count > 1 {
                    Text("长按拖动可调整\(noun)显示顺序。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RoseInkTheme.surface)
        .navigationTitle("\(ownerKey) · \(noun)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加\(noun)")
            }
        }
        .alert("添加\(noun)", isPresented: $showAdd) {
            TextField(placeholder, text: $newName)
            Button("取消", role: .cancel) { newName = "" }
            Button("添加") {
                if case .failure(let err) = subjectStore.add(name: newName, for: ownerKey), err != .empty {
                    self.error = err.localizedDescription
                }
                newName = ""
            }
        }
        .alert("重命名\(noun)", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        ), presenting: renaming) { item in
            TextField("\(noun)名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if case .failure(let err) = subjectStore.rename(id: item.id, to: renameText), err != .empty {
                    self.error = err.localizedDescription
                }
                renaming = nil
            }
        }
        .confirmationDialog(
            "删除\(noun)『\(deleting?.name ?? "")』？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { item in
            Button("删除\(noun)", role: .destructive) {
                subjectStore.delete(id: item.id)
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: { _ in
            Text("历史学习记录会完整保留，仅从「\(ownerKey)」的\(noun)列表中移除。")
        }
        .ledgerError($error)
    }
}

struct PlanManagementDialogsModifier: ViewModifier {
    @Bindable var model: PlanManagementModel
    @Environment(\.modelContext) private var context
    @Query private var actions: [ActionItem]

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "删除固定习惯『\(model.templateToDelete?.title ?? "")』？",
                isPresented: Binding(get: { model.templateToDelete != nil }, set: { if !$0 { model.templateToDelete = nil } }),
                titleVisibility: .visible,
                presenting: model.templateToDelete
            ) { template in
                Button("停用并删除模板", role: .destructive) {
                    deleteTemplate(template)
                    model.templateToDelete = nil
                }
                Button("取消", role: .cancel) { model.templateToDelete = nil }
            } message: { _ in
                Text("删除后下周起不再自动生成该习惯，已有的历史学习记录会完整保留。")
            }
            .ledgerError($model.error)
    }

    private func deleteTemplate(_ template: WeeklyTemplate) {
        let id = template.id
        for action in actions where action.weeklyTemplateId == id {
            action.weeklyTemplateId = nil
        }
        context.delete(template)
        do { try LedgerStore.save(context) }
        catch { model.error = error.localizedDescription }
    }
}

extension View {
    func planManagementDialogs(_ model: PlanManagementModel) -> some View {
        modifier(PlanManagementDialogsModifier(model: model))
    }
}
