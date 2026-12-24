import Foundation

struct SessionFact {
    let startedAt: Date
    let weekKey: String
    let durationSeconds: Int
    let countDelta: Int
    let categoryName: String
    let colorToken: String
    let actionItemId: UUID?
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
