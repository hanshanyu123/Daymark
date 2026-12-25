import SwiftData
import SwiftUI

struct GrowthView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Segment: String, CaseIterable { case overview = "统计", history = "记录", review = "复盘" }
    @Environment(\.modelContext) private var context
    @Environment(SubjectStore.self) private var subjectStore
    @Environment(CalendarSyncService.self) private var calendarSync
    @Query(sort: \StudySession.startedAt, order: .reverse) private var sessions: [StudySession]
    @Query private var actions: [ActionItem]
    @State private var segment: Segment = .overview
    @State private var chartDays = 7
    @State private var offset = 0
    @State private var query = ""
    @State private var filter = RecordFilter.all
    @State private var pendingDeletion: StudySession?
    @State private var editor: StudySession?
    @State private var manual = false
    @State private var distributionByTask = true
    @State private var error: String?
    private let weeks = WeekCalculator()

    var body: some View {
        content
        .navigationTitle("总览")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(RoseInkTheme.surface, for: .navigationBar, .tabBar)
        .background(RoseInkTheme.surface.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("补录") { manual = true } }
        }
        .sheet(isPresented: $manual) { ManualSessionSheet(sync: calendarSync.autoRecords) }
        .sheet(item: $editor) { ManualSessionSheet(session: $0, sync: false).presentationDetents([.large]) }
        .confirmationDialog("删除这条记录？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { session in
            Button("确认删除", role: .destructive) { remove(session) }
            Button("取消", role: .cancel) {}
        } message: { session in
            Text(session.deletionDetails)
        }
        .ledgerError($error)
    }

    @ViewBuilder private var content: some View {
        if segment == .history {
            pages.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                             prompt: "搜索标题、学科或备注")
        } else {
            pages
        }
    }

    private var pages: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            List {
                RoseInkTabs(values: Segment.allCases, selection: $segment, title: { $0.rawValue })
                    .roseInkRow(vertical: 0)
                switch segment {
                case .overview: overview(now: timeline.date)
                case .history: history
                case .review:
                    Section {
                        WeekSwitcher(offset: $offset, today: timeline.date).roseInkRow()
                        NavigationLink("查看与填写复盘") {
                            WeeklyReviewView(date: weeks.week(timeline.date, shiftedBy: offset))
                        }.roseInkRow(separator: true)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(RoseInkTheme.surface)
        }
    }

    @ViewBuilder private func overview(now: Date) -> some View {
        let facts = LedgerStore.facts(for: sessions, actions: actions, weeks: weeks)
        let weekly = facts.filter { $0.weekKey == weeks.key(for: now) }
        let bars = LedgerStatistics.daily(facts, through: now, count: chartDays, weeks: weeks)
        let today = bars.last?.seconds ?? 0
        let weeklySeconds = weekly.reduce(0) { $0 + $1.durationSeconds }
        let streak = LedgerStatistics.streak(facts, today: now, weeks: weeks)
        let distribution = distributionByTask ? taskDistribution(weekly) : LedgerStatistics.categories(weekly)
        Section {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                OverviewMetric(label: "今日已学", seconds: today)
                OverviewMetric(label: "本周已学", seconds: weeklySeconds)
                OverviewMetric(label: "连续打卡", count: streak)
            }
            .roseInkRow(vertical: 16)
        }
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    cardTitle("每日学习").fixedSize()
                    Spacer(minLength: 8)
                    chartRangePicker.frame(maxWidth: 172)
                }
                VStack(alignment: .leading, spacing: 10) {
                    cardTitle("每日学习")
                    chartRangePicker
                }
            }
            .padding(.horizontal, 4)
            DailyStudyChart(days: bars, weeks: weeks)
        }
        .roseInkRow(vertical: 12, horizontal: 18)

        FocusHoursChart(hours: FocusHours(sessions: sessions, through: now, weeks: weeks))
            .roseInkRow(vertical: 12, horizontal: 18)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                cardTitle("本周投入占比")
                Spacer()
                Menu {
                    Picker("分组", selection: $distributionByTask) {
                        Text("按任务").tag(true)
                        Text("按学科").tag(false)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(distributionByTask ? "按任务" : "按学科")
                            .font(.footnote.weight(.medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoseInkTheme.surfaceSubtle, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
            }

            if distribution.isEmpty {
                Text("本周还没有计时记录").foregroundStyle(RoseInkTheme.textSecondary)
            } else {
                ForEach(distribution) { item in
                    let ratio = Double(item.seconds) / Double(max(1, weeklySeconds))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.name).foregroundStyle(RoseInkTheme.textPrimary)
                            Spacer()
                            Text("\(ratio.formatted(.percent.precision(.fractionLength(0)))) · \(LedgerFormat.shortDuration(item.seconds))")
                                .font(.caption).foregroundStyle(RoseInkTheme.textSecondary)
                        }
                        ProgressView(value: ratio)
                            .tint(RoseInkTheme.accent)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .roseInkRow(vertical: 12)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                cardTitle("学习热力图")
                Spacer()
                Text("近一年").font(.subheadline).foregroundStyle(RoseInkTheme.textSecondary)
            }
            .padding(.horizontal, 4)
            StudyHeatmap(facts: facts, today: now)
        }
        .roseInkRow(vertical: 12, horizontal: 18)
    }

    private var chartRangePicker: some View {
        Picker("图表范围", selection: $chartDays) {
            Text("近 7 天").tag(7)
            Text("近 4 周").tag(28)
        }
        .pickerStyle(.segmented)
    }

    private func cardTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(RoseInkTheme.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private func taskDistribution(_ weekly: [SessionFact]) -> [LedgerStatistics.Category] {
        return Dictionary(grouping: weekly.filter { $0.durationSeconds > 0 }, by: \.title).map { title, records in
            LedgerStatistics.Category(name: title, seconds: records.reduce(0) { $0 + $1.durationSeconds },
                                      colorToken: records.first?.colorToken ?? "blue")
        }.sorted { $0.seconds == $1.seconds ? $0.name < $1.name : $0.seconds > $1.seconds }
    }

    private var filters: [RecordFilter] {
        var seen = Set<String>()
        var options: [RecordFilter] = [.all]
        let titles = actions.filter { !$0.isArchived }.sorted { $0.sortOrder < $1.sortOrder }.map(\.title)
        for title in titles + sessions.map(\.title) where !title.isEmpty && seen.insert(title.lowercased()).inserted {
            options.append(.action(title))
        }
        for category in subjectStore.subjects.map(\.name) + sessions.map(\.categoryName)
            where !category.isEmpty && seen.insert(category.lowercased()).inserted {
            options.append(.category(category))
        }
        return options
    }

    @ViewBuilder private var history: some View {
        let filtered = sessions.filter { filter.matches($0, query: query) }
        let grouped = Dictionary(grouping: filtered) { weeks.calendar.startOfDay(for: $0.startedAt) }
        let searching = filter != .all || !query.ledgerTrimmed.isEmpty
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { option in
                    Button {
                        filter = option
                    } label: {
                        Text(option.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(filter == option ? RoseInkTheme.accent : RoseInkTheme.textSecondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(filter == option ? RoseInkTheme.accentSoft : RoseInkTheme.surfaceRaised, in: Capsule())
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .roseInkRow(vertical: 6)
        if searching && !filtered.isEmpty {
            Text(RecordSummary(filtered).label)
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .foregroundStyle(RoseInkTheme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(RoseInkTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 16))
                .roseInkRow(vertical: 4)
        }
        if filtered.isEmpty {
            Text(searching ? "没有匹配的记录" : "开始专注或补录后，学习记录会出现在这里")
                .foregroundStyle(RoseInkTheme.textSecondary).roseInkRow()
        }
        ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
            Section(LedgerFormat.day(day)) {
                ForEach(grouped[day] ?? []) { session in
                    Button { editor = session } label: { SessionRow(session: session) }
                        .buttonStyle(.plain)
                        .roseInkRow(separator: true, vertical: 8)
                        .swipeActions(allowsFullSwipe: false) {
                            Button(role: .destructive) { pendingDeletion = session } label: { Label("删除", systemImage: "trash") }
                        }
                }
            }
        }
    }

    private func remove(_ session: StudySession) {
        do {
            try DailyCheckInStore.deleteRecord(session, in: context)
            Task { calendarSync.pushPending(in: context) }
        } catch { self.error = error.localizedDescription }
    }
}

struct SessionRow: View {
    let session: StudySession
    var showDate = false
    var crossWeekSeconds: Int? = nil

    var body: some View {
        let segmentCount = session.focusSegments.count
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.displayTitle)
                    .font(.body.weight(.medium)).foregroundStyle(RoseInkTheme.textPrimary)
                Spacer(minLength: 4)
                if session.calendarSyncStatusRaw != "none" {
                    SyncGlyph(raw: session.calendarSyncStatusRaw).font(.caption).foregroundStyle(RoseInkTheme.textSecondary)
                }
            }
            Text("\(showDate ? LedgerFormat.day(session.startedAt) + " · " : "")\(timeLabel) · \(metricLabel)\(segmentCount > 1 ? " · 含 \(segmentCount) 段" : "")\(contributionLabel)")
                .font(.subheadline).foregroundStyle(RoseInkTheme.textSecondary)
            if !session.categoryName.isEmpty {
                Label {
                    Text(session.categoryName)
                } icon: {
                    Image(systemName: "circle.fill").font(.caption2)
                        .foregroundStyle(RoseInkTheme.accent)
                }
                .font(.caption).foregroundStyle(RoseInkTheme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var contributionLabel: String {
        guard let crossWeekSeconds, crossWeekSeconds > 0 else { return "" }
        return " · 本周计入 \(LedgerFormat.hoursOrMinutes(crossWeekSeconds))"
    }

    private var timeLabel: String {
        if session.isTimedWorkout {
            return LedgerFormat.range(session.startedAt, session.endedAt)
        }
        return session.countDelta > 0 ? LedgerFormat.time(session.startedAt) : LedgerFormat.range(session.startedAt, session.endedAt)
    }

    private var metricLabel: String {
        if session.isTimedWorkout {
            let durationText = session.workoutDurationLabel
            return session.countDelta > 0 ? "\(durationText) · +\(session.countDelta) 次" : durationText
        }
        return session.countDelta > 0 ? "+\(session.countDelta) 次" : LedgerFormat.hoursOrMinutes(session.durationSeconds)
    }
}


private struct OverviewMetric: View {
    let label: String
    let parts: [LedgerFormat.DurationPart]
    let spokenValue: String

    init(label: String, count: Int) {
        self.label = label
        parts = [.init(value: count, unit: "天")]
        spokenValue = "\(count) 天"
    }

    init(label: String, seconds: Int) {
        self.label = label
        parts = LedgerFormat.durationParts(seconds, style: .compact)
        spokenValue = LedgerFormat.hoursOrMinutes(seconds)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(RoseInkTheme.textSecondary)
            Text(metric)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spokenValue)
    }

    private var metric: AttributedString {
        var text = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { text.append(AttributedString(" ")) }
            var figure = AttributedString(String(part.value))
            figure.font = .system(size: 30, weight: .medium)
            figure.foregroundColor = RoseInkTheme.heroNumber
            var unit = AttributedString(part.unit)
            unit.font = .caption
            unit.foregroundColor = RoseInkTheme.textSecondary
            text.append(figure)
            text.append(unit)
        }
        return text
    }
}
