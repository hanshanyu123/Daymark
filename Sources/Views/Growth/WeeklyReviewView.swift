import SwiftData
import SwiftUI
import UIKit

struct WeeklyReviewView: View {
    let date: Date
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \StudySession.startedAt, order: .reverse) private var sessions: [StudySession]
    @Query private var actions: [ActionItem]
    @Query private var reviews: [WeeklyReview]
    @State private var highlights = ""
    @State private var blockers = ""
    @State private var nextWeekFocus = ""
    @State private var initialized = false
    @State private var report: ReportImage?
    @State private var message: String?
    @State private var error: String?
    @State private var feedback = 0
    private let weeks = WeekCalculator()
    private var key: String { weeks.key(for: date) }
    private var review: WeeklyReview? { reviews.first { $0.weekKey == key } }

    var body: some View {
        let facts = LedgerStore.facts(for: sessions, actions: actions, weeks: weeks).filter { $0.weekKey == key }
        let recordIDs = Set(facts.compactMap(\.sessionID))
        let records = sessions.filter { recordIDs.contains($0.id) }
        let weekActions = actions.filter { $0.weekKey == key && !$0.isArchived }
        let goals = WeeklyGoal.results(for: date, today: .now, actions: weekActions, facts: facts, weeks: weeks)
        let seconds = facts.reduce(0) { $0 + $1.durationSeconds }
        let done = weekActions.filter { $0.progress(with: facts).complete }.count
        let categories = LedgerStatistics.categories(facts)
        let outputs = records.map(\.summary).filter { !$0.ledgerTrimmed.isEmpty }

        List {
            Section(weeks.label(for: date)) {
                LabeledContent("学习总时长", value: LedgerFormat.hoursOrMinutes(seconds))
                LabeledContent("完成行动", value: "\(done)/\(weekActions.count)")
                if let completedAt = review?.completedAt {
                    LabeledContent("已保存复盘", value: LedgerFormat.day(completedAt))
                }
            }
            if !goals.isEmpty {
                Section("本周目标达成") {
                    ForEach(goals) { WeeklyGoalRow(goal: $0) }
                }
            }
            if !categories.isEmpty {
                Section("科目投入") {
                    ForEach(categories) { LabeledContent($0.name, value: LedgerFormat.hoursOrMinutes($0.seconds)) }
                }
            }
            if !outputs.isEmpty {
                Section("主要产出") { ForEach(Array(outputs.enumerated()), id: \.offset) { Text($0.element) } }
            }
            Section("本周收获") { TextField("记下这周的收获", text: $highlights, axis: .vertical).lineLimit(2...6) }
            Section("阻碍与原因") { TextField("遇到了什么阻碍？", text: $blockers, axis: .vertical).lineLimit(2...6) }
            Section("下周调整") { TextField("下周打算怎么做？", text: $nextWeekFocus, axis: .vertical).lineLimit(2...6) }
            Section {
                Button("将本周未完成任务顺延到下周") {
                    do {
                        let count = try LedgerStore.rollForward(weekActions, facts: facts, weekOf: date, in: context)
                        message = count == 0 ? "没有新的未完成行动需要顺延。" : "已在下周创建 \(count) 个行动。"
                        if count > 0 { feedback += 1 }
                    } catch { self.error = error.localizedDescription }
                }
                Button("生成周报图") {
                    makeReport(seconds: seconds, done: done, total: weekActions.count,
                               goals: goals, categories: categories, outputs: Array(outputs.prefix(6)))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("周复盘")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("保存", action: save) }
        }
        .onAppear {
            guard !initialized else { return }
            highlights = review?.highlights ?? ""
            blockers = review?.blockers ?? ""
            nextWeekFocus = review?.nextWeekFocus ?? ""
            initialized = true
        }
        .sheet(item: $report) { WeeklyReportPreview(report: $0).presentationDetents([.large]) }
        .alert("顺延结果", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .sensoryFeedback(.success, trigger: feedback)
        .ledgerError($error)
    }

    private func save() {
        let row = review ?? WeeklyReview(weekKey: key)
        if review == nil { context.insert(row) }
        row.highlights = highlights.ledgerTrimmed
        row.blockers = blockers.ledgerTrimmed
        row.nextWeekFocus = nextWeekFocus.ledgerTrimmed
        row.updatedAt = .now
        row.completedAt = .now
        do { try LedgerStore.save(context); feedback += 1 }
        catch { self.error = error.localizedDescription }
    }

    @MainActor private func makeReport(seconds: Int, done: Int, total: Int,
                                      goals: [WeeklyGoal], categories: [LedgerStatistics.Category], outputs: [String]) {
        let view = WeeklyReportImageView(period: weeks.label(for: date), seconds: seconds, done: done, total: total,
                                         goals: goals, categories: categories, outputs: outputs, highlights: highlights,
                                         blockers: blockers, nextWeekFocus: nextWeekFocus)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, .medium)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let data = image.pngData() else {
            error = "无法生成周报图。"
            return
        }
        do {
            let url = try ExportFile.write(data, named: "Daymark-周报-\(key).png")
            report = ReportImage(image: image, url: url)
        } catch { self.error = error.localizedDescription }
    }
}

struct WeeklyGoalRow: View {
    let goal: WeeklyGoal

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(goal.label).font(.subheadline.weight(.medium))
            if !goal.missed.isEmpty {
                Text("\(goal.missed.joined(separator: "、"))未达每日目标")
                    .font(.footnote)
                    .foregroundStyle(RoseInkTheme.textSecondary)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 3)
    }
}
