import Foundation

struct SessionFact {
    let startedAt: Date
    let weekKey: String
    let durationSeconds: Int
    let countDelta: Int
    let categoryName: String
    let colorToken: String
    let actionItemId: UUID?
    var sessionID: UUID? = nil
    var title = ""
}

struct ActionProgress {
    let value: Int
    let target: Int
    let manuallyComplete: Bool
    var complete: Bool { manuallyComplete || value >= target }
    var fraction: Double { min(1, Double(value) / Double(max(target, 1))) }
}

struct LedgerStatistics {
    struct Day: Identifiable {
        let date: Date
        let seconds: Int
        let records: Int
        var id: Date { date }
    }

    struct Category: Identifiable {
        let name: String
        let seconds: Int
        let colorToken: String
        var id: String { name }
    }

    /// Day weights come from the union of the best available segment ranges, clipped to the record bounds.
    /// Rounding cumulative totals leaves the final slice with exactly the remaining net seconds.
    static func dailyShares(seconds: Int, start: Date, end: Date, segments: [FocusSegment],
                            weeks: WeekCalculator) -> [(day: Date, seconds: Int)] {
        intervalShares(seconds: seconds, start: start, end: end, segments: segments,
                       component: .day, calendar: weeks.calendar)
    }

    static func intervalShares(seconds: Int, start: Date, end: Date, segments: [FocusSegment],
                               component: Calendar.Component, calendar: Calendar) -> [(day: Date, seconds: Int)] {
        guard seconds > 0, start < end else { return [] }
        var weights: [Date: TimeInterval] = [:]
        var previousEnd = start
        let usable = segments.filter { max(start, $0.start) < min(end, $0.end) }
        let intervals = usable.isEmpty ? [FocusSegment(start: start, end: end)] : usable.sorted { $0.start < $1.start }
        for interval in intervals {
            var cursor = max(start, previousEnd, interval.start)
            let finish = min(end, interval.end)
            guard cursor < finish else { continue }
            previousEnd = finish
            while cursor < finish, let day = calendar.dateInterval(of: component, for: cursor), day.end > cursor {
                let boundary = min(finish, day.end)
                weights[day.start, default: 0] += boundary.timeIntervalSince(cursor)
                cursor = boundary
            }
        }
        let days = weights.keys.sorted()
        let total = days.reduce(0.0) { $0 + (weights[$1] ?? 0) }
        guard total > 0 else { return [] }

        var cumulative = 0.0
        var allocated = 0
        return days.enumerated().compactMap { index, day in
            cumulative += weights[day] ?? 0
            let rounded = (Double(seconds) * (cumulative / total)).rounded()
            let target = index == days.count - 1 || rounded >= Double(seconds) ? seconds : Int(rounded)
            let share = target - allocated
            allocated = target
            return share > 0 ? (day, share) : nil
        }
    }

    static func seconds(on date: Date, facts: [SessionFact], calendar: Calendar = .current) -> Int {
        facts.reduce(0) { total, fact in
            total + (calendar.isDate(fact.startedAt, inSameDayAs: date) ? fact.durationSeconds : 0)
        }
    }

    static func seconds(in weekKey: String, facts: [SessionFact]) -> Int {
        facts.reduce(0) { $0 + ($1.weekKey == weekKey ? $1.durationSeconds : 0) }
    }

    static func progress(id: UUID, weekKey: String, day: Date?, kind: TrackingKind, target: Int,
                         manuallyComplete: Bool, facts: [SessionFact],
                         calendar: Calendar = .current) -> ActionProgress {
        let matches = facts.filter { fact in
            guard fact.actionItemId == id, fact.weekKey == weekKey else { return false }
            return day.map { calendar.isDate(fact.startedAt, inSameDayAs: $0) } ?? true
        }
        let value: Int
        switch kind {
        case .duration: value = matches.reduce(0) { $0 + $1.durationSeconds }
        case .count: value = matches.reduce(0) { $0 + $1.countDelta }
        case .check: value = manuallyComplete ? 1 : 0
        }
        return ActionProgress(value: value, target: kind == .duration ? target * 60 : target,
                              manuallyComplete: manuallyComplete)
    }

    static func daily(_ facts: [SessionFact], through date: Date, count: Int,
                      weeks: WeekCalculator = .init()) -> [Day] {
        let today = weeks.calendar.startOfDay(for: date)
        let grouped = Dictionary(grouping: facts) { weeks.calendar.startOfDay(for: $0.startedAt) }
        return (0..<count).map { offset in
            let day = weeks.day(today, shiftedBy: offset - count + 1)
            let records = grouped[day] ?? []
            return Day(date: day, seconds: records.reduce(0) { $0 + $1.durationSeconds }, records: records.count)
        }
    }

    static func streak(_ facts: [SessionFact], today: Date, weeks: WeekCalculator = .init()) -> Int {
        let activeDays = Set(facts.map { weeks.calendar.startOfDay(for: $0.startedAt) })
        var day = weeks.calendar.startOfDay(for: today)
        if !activeDays.contains(day) { day = weeks.day(day, shiftedBy: -1) }
        var count = 0
        while activeDays.contains(day) {
            count += 1
            day = weeks.day(day, shiftedBy: -1)
        }
        return count
    }

    static func categories(_ facts: [SessionFact]) -> [Category] {
        Dictionary(grouping: facts, by: \.categoryName).map { name, records in
            Category(name: name.isEmpty ? "未分类" : name,
                     seconds: records.reduce(0) { $0 + $1.durationSeconds },
                     colorToken: records.first?.colorToken ?? "blue")
        }
        .filter { $0.seconds > 0 }
        .sorted { $0.seconds == $1.seconds ? $0.name < $1.name : $0.seconds > $1.seconds }
    }

    static func eligibleForRollover(complete: Bool, source: UUID, carried: Set<UUID>) -> Bool {
        !complete && !carried.contains(source)
    }
}
