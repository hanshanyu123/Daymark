import Foundation

struct WeeklyGoal: Identifiable {
    let id: UUID
    let title: String
    let achieved: Int
    let total: Int
    let missed: [String]
    let isCount: Bool
    let isCurrent: Bool

    var label: String {
        let period = isCount ? "本周" : (isCurrent ? "截至今日已达标" : "每日达标")
        return "\(title) · \(period) \(achieved) / \(total) \(isCount ? "次" : "天")"
    }

    static func results(for date: Date, today: Date, actions: [ActionItem], facts: [SessionFact],
                        weeks: WeekCalculator = .init()) -> [WeeklyGoal] {
        let week = weeks.interval(for: date)
        let key = weeks.key(for: date)
        let current = key == weeks.key(for: today)
        let todayStart = weeks.calendar.startOfDay(for: today)
        let days = (0..<7).map { weeks.day(week.start, shiftedBy: $0) }.filter { $0 <= todayStart }
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let habits = actions.filter { $0.weekKey == key && $0.scope == .week && !$0.isArchived }
        return habits.sorted { $0.sortOrder < $1.sortOrder }.compactMap { item in
            if item.trackingKind == .count {
                let progress = item.progress(with: facts)
                return WeeklyGoal(id: item.id, title: item.title, achieved: progress.value, total: progress.target,
                                  missed: [], isCount: true, isCurrent: current)
            }
            guard item.trackingKind == .duration, let target = item.dailyTargetMinutes, target > 0, !days.isEmpty else {
                return nil
            }
            let missed = days.enumerated().compactMap { index, day in
                let progress = LedgerStatistics.progress(id: item.id, weekKey: key, day: day, kind: .duration,
                                                         target: target, manuallyComplete: false, facts: facts,
                                                         calendar: weeks.calendar)
                return progress.complete ? nil : names[index]
            }
            return WeeklyGoal(id: item.id, title: item.title, achieved: days.count - missed.count, total: days.count,
                              missed: missed, isCount: false, isCurrent: current)
        }
    }
}

enum RecordFilter: Hashable {
    case all
    case action(String)
    case category(String)

    var label: String {
        switch self {
        case .all: return "全部"
        case .action(let name), .category(let name): return name
        }
    }

    func matches(_ record: StudySession, query: String) -> Bool {
        switch self {
        case .all: break
        case .action(let name): guard record.title.caseInsensitiveCompare(name) == .orderedSame else { return false }
        case .category(let name): guard record.categoryName.caseInsensitiveCompare(name) == .orderedSame else { return false }
        }
        let term = query.ledgerTrimmed
        return term.isEmpty || [record.title, record.categoryName, record.summary].contains {
            $0.localizedCaseInsensitiveContains(term)
        }
    }
}

struct RecordSummary {
    let count: Int
    let studySeconds: Int
    let workoutSeconds: Int

    init(_ records: [StudySession]) {
        count = records.count
        studySeconds = records.reduce(0) { $0 + ($1.isFitnessRecord ? 0 : $1.durationSeconds) }
        workoutSeconds = records.reduce(0) { total, record in
            total + (record.isTimedWorkout ? Int(record.endedAt.timeIntervalSince(record.startedAt)) : 0)
        }
    }

    var label: String {
        if studySeconds > 0 {
            return "共 \(count) 次 · 累计 \(LedgerFormat.shortDuration(studySeconds))"
        }
        if workoutSeconds > 0 {
            return "共 \(count) 次 · 训练时长 \(LedgerFormat.shortDuration(workoutSeconds))"
        }
        return "共 \(count) 次"
    }
}

struct FocusHours {
    let seconds: [Int]

    init(sessions: [StudySession], through today: Date, weeks: WeekCalculator = .init()) {
        let calendar = weeks.calendar
        let first = weeks.day(calendar.startOfDay(for: today), shiftedBy: -27)
        let end = weeks.day(calendar.startOfDay(for: today), shiftedBy: 1)
        var totals = Array(repeating: 0, count: 24)
        for session in sessions where session.durationSeconds > 0 && !session.isFitnessRecord
            && session.endedAt > first && session.startedAt < end {
            let shares = LedgerStatistics.intervalShares(seconds: session.durationSeconds, start: session.startedAt,
                                                         end: session.endedAt, segments: session.focusSegments,
                                                         component: .hour, calendar: calendar)
            for share in shares where share.day >= first && share.day < end {
                totals[calendar.component(.hour, from: share.day)] += share.seconds
            }
        }
        seconds = totals
    }

    // Pick the strongest adjacent pair, excluding empty hours from its displayed range.
    var peak: Range<Int>? {
        var best = 0
        var range: Range<Int>?
        for hour in 0..<23 {
            let total = seconds[hour] + seconds[hour + 1]
            guard total > best else { continue }
            best = total
            let start = seconds[hour] == 0 ? hour + 1 : hour
            let end = seconds[hour + 1] == 0 ? hour + 1 : hour + 2
            range = start..<end
        }
        return range
    }

    var conclusion: String {
        guard let peak else { return "近 4 周暂无专注记录" }
        let start = peak.lowerBound
        let end = peak.upperBound
        if start >= 1 && end <= 12 {
            return "近 4 周最常专注：上午 \(start) 点 – \(end) 点"
        }
        return "近 4 周最常专注：\(start) 点 – \(end) 点"
    }
}
