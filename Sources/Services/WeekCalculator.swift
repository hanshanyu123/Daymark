import Foundation

struct WeekCalculator {
    var calendar: Calendar

    init(timeZone: TimeZone = .current) {
        calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
    }

    func key(for date: Date) -> String {
        let fields = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", fields.yearForWeekOfYear ?? 0, fields.weekOfYear ?? 0)
    }

    func start(of key: String) -> Date? {
        let parts = key.components(separatedBy: "-W")
        guard parts.count == 2, let year = Int(parts[0]), let week = Int(parts[1]) else { return nil }
        var fields = DateComponents()
        fields.yearForWeekOfYear = year
        fields.weekOfYear = week
        fields.weekday = 2
        guard let start = calendar.date(from: fields), self.key(for: start) == key else { return nil }
        return start
    }

    func interval(for date: Date) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date)!
    }

    func day(_ date: Date, shiftedBy days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: date)!
    }

    func week(_ date: Date, shiftedBy weeks: Int) -> Date {
        day(interval(for: date).start, shiftedBy: weeks * 7)
    }

    func label(for date: Date) -> String {
        let start = interval(for: date).start
        let end = day(start, shiftedBy: 6)
        let style = Date.FormatStyle(locale: Locale(identifier: "zh_CN"), calendar: calendar,
                                     timeZone: calendar.timeZone).month(.defaultDigits).day()
        return "第 \(calendar.component(.weekOfYear, from: start)) 周 · \(start.formatted(style))—\(end.formatted(style))"
    }
}
