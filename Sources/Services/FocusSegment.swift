import Foundation

struct FocusSegment: Codable, Equatable, Sendable {
    var start: Date
    var end: Date

    static func mergedForCalendar(_ raw: [FocusSegment], minPauseSeconds: TimeInterval = 300) -> [FocusSegment] {
        let threshold = minPauseSeconds <= 0 ? TimeInterval.infinity : minPauseSeconds
        let ordered = raw.filter { $0.end.timeIntervalSince($0.start) >= 1 }.sorted { $0.start < $1.start }
        var merged: [FocusSegment] = []
        for segment in ordered {
            if let last = merged.last, segment.start.timeIntervalSince(last.end) < threshold {
                merged[merged.count - 1].end = max(last.end, segment.end)
            } else {
                merged.append(segment)
            }
        }
        return merged
    }

    static func mergedForCalendar(_ raw: [FocusSegment], maxPauseGapMinutes: Int) -> [FocusSegment] {
        let seconds: TimeInterval = maxPauseGapMinutes <= 0 ? .infinity : TimeInterval(maxPauseGapMinutes * 60)
        return mergedForCalendar(raw, minPauseSeconds: seconds)
    }
}
