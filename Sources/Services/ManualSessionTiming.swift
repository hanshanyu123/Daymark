import Foundation

struct ManualSessionTiming: Equatable {
    var start: Date
    var end: Date

    mutating func setDuration(minutes: Int) {
        start = end.addingTimeInterval(-Double(minutes) * 60)
    }

    mutating func correctStartChange(now: Date) {
        guard start >= end else { return }
        end = min(now, start.addingTimeInterval(3600))
        if end.timeIntervalSince(start) < 60 {
            start = end.addingTimeInterval(-1800)
        }
    }

    mutating func correctEndChange() {
        if end <= start { start = end.addingTimeInterval(-1800) }
    }
}
