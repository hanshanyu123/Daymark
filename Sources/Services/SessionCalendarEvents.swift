import CryptoKit
import Foundation
import SwiftData

private struct SessionCalendarBindings: Codable {
    var identifiers: [String]
    var lookupStarts: [Date?]
}

struct StoredFocusSegments: Codable {
    let parts: [FocusSegment]
    let calendarSplitThresholdMinutes: Int

    static func isValid(_ json: String, start: Date, end: Date, dateTolerance: TimeInterval) -> Bool {
        if json.isEmpty { return true }
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        let parts: [FocusSegment]
        if let stored = try? decoder.decode(Self.self, from: data) {
            guard FocusPreferences.allowedCalendarSplitThresholds.contains(stored.calendarSplitThresholdMinutes) else { return false }
            parts = stored.parts
        } else if let legacy = try? decoder.decode([FocusSegment].self, from: data) {
            parts = legacy
        } else {
            return false
        }
        let earliest = start.addingTimeInterval(-dateTolerance)
        let latest = end.addingTimeInterval(dateTolerance)
        var previousEnd = earliest
        for part in parts {
            guard part.start >= previousEnd, part.end > part.start, part.end <= latest else { return false }
            previousEnd = part.end
        }
        return true
    }
}

extension StudySession {
    var isTimedWorkout: Bool {
        durationSeconds == 0 && endedAt > startedAt
    }

    var isLegacyWatchWorkout: Bool { importedEntryId?.hasPrefix("watch:") == true }

    var isFitnessRecord: Bool {
        isLegacyWatchWorkout || sourceRaw == SessionSource.workout.rawValue || categoryName == LedgerCategory.fitness.rawValue
    }

    var deletionDetails: String {
        let timed = isTimedWorkout || isLegacyWatchWorkout
        let duration = timed ? workoutDurationLabel : LedgerFormat.duration(durationSeconds)
        let metric = timed ? "训练时长" : "净时长"
        let warning = timed ? "\n确认后将删除真实训练时段及其已同步的日历事件。" : ""
        return "\(title) · \(LedgerFormat.day(startedAt))\n\(LedgerFormat.range(startedAt, endedAt)) · \(metric) \(duration)\(warning)"
    }

    // Older arrays retain the long pauses between their calendar-merged segments.
    var focusSegments: [FocusSegment] {
        let data = Data(segmentsJSON.utf8)
        let saved = (try? JSONDecoder().decode(StoredFocusSegments.self, from: data).parts)
            ?? (try? JSONDecoder().decode([FocusSegment].self, from: data)) ?? []
        let valid = saved.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        return valid.isEmpty ? [FocusSegment(start: startedAt, end: endedAt)] : valid
    }

    var workoutDurationLabel: String { LedgerFormat.workoutDuration(from: startedAt, to: endedAt) }

    func storeRawSegments(_ parts: [FocusSegment], splitThresholdMinutes: Int) throws {
        let data = try JSONEncoder().encode(StoredFocusSegments(parts: parts, calendarSplitThresholdMinutes: splitThresholdMinutes))
        segmentsJSON = String(decoding: data, as: UTF8.self)
    }

    var calendarIdentifiers: [String] { calendarBindings.identifiers }

    fileprivate var calendarBindings: SessionCalendarBindings {
        let data = Data(calendarEventIdentifiersJSON.utf8)
        if let saved = try? JSONDecoder().decode(SessionCalendarBindings.self, from: data) { return saved }
        let legacy = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        let identifiers = legacy.isEmpty ? (calendarEventIdentifier.map { [$0] } ?? []) : legacy
        return SessionCalendarBindings(identifiers: identifiers, lookupStarts: [calendarLookupStart])
    }

    fileprivate func storeCalendarBindings(_ bindings: SessionCalendarBindings) {
        calendarEventIdentifiersJSON = bindings.identifiers.isEmpty ? "" : Self.json(bindings)
        calendarEventIdentifier = bindings.identifiers.first.flatMap { $0.isEmpty ? nil : $0 }
    }

    func clearCalendarBindings() {
        storeCalendarBindings(SessionCalendarBindings(identifiers: [], lookupStarts: []))
        calendarLookupStart = nil
    }

    var calendarExports: [ICSExporter.Event] {
        if isTimedWorkout {
            var notes = summary
            if !notes.isEmpty { notes += "\n" }
            notes += "训练时长 \(workoutDurationLabel)"
            return [ICSExporter.Event(id: calendarMarker(for: 0), title: displayTitle, notes: notes,
                                      start: startedAt, end: endedAt)]
        }
        let stored = try? JSONDecoder().decode(StoredFocusSegments.self, from: Data(segmentsJSON.utf8))
        let raw = focusSegments
        let merged = stored.map {
            FocusSegment.mergedForCalendar(raw, maxPauseGapMinutes: $0.calendarSplitThresholdMinutes)
        } ?? raw
        let segments = merged.isEmpty ? raw : merged
        return segments.enumerated().map { index, part in
            var notes = summary
            if durationSeconds > 0 {
                if !notes.isEmpty { notes += "\n" }
                notes += "净专注 \(LedgerFormat.duration(durationSeconds))"
                if segments.count > 1 { notes += " · 第 \(index + 1)/\(segments.count) 段" }
            }
            let end = part.end > part.start ? part.end : part.start.addingTimeInterval(60)
            return ICSExporter.Event(id: calendarMarker(for: index), title: displayTitle, notes: notes,
                                     start: part.start, end: end)
        }
    }

    func calendarMarker(for index: Int) -> UUID {
        guard index > 0 else { return id }
        var bytes = Array(SHA256.hash(data: Data("\(id.uuidString)/\(index)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    private static func json<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
enum SessionCalendarSync {
    static func reconcile(_ session: StudySession, in context: ModelContext,
                          upsert: (ICSExporter.Event, String?, Date?) throws -> String) throws {
        let events = session.calendarExports
        var bindings = session.calendarBindings
        let storedCount = max(bindings.identifiers.count, bindings.lookupStarts.count)
        if storedCount > events.count {
            for index in events.count..<storedCount {
                let identifier = bindings.identifiers.indices.contains(index) && !bindings.identifiers[index].isEmpty
                    ? bindings.identifiers[index] : nil
                let lookup = bindings.lookupStarts.indices.contains(index) ? bindings.lookupStarts[index] : nil
                LedgerStore.queueCalendarDeletion(id: session.calendarMarker(for: index),
                                                  identifier: identifier, lookup: lookup, in: context)
            }
        }

        bindings.identifiers = Array(bindings.identifiers.prefix(events.count))
        bindings.identifiers += Array(repeating: "", count: events.count - bindings.identifiers.count)
        bindings.lookupStarts = Array(bindings.lookupStarts.prefix(events.count))
        bindings.lookupStarts += Array(repeating: nil, count: events.count - bindings.lookupStarts.count)
        for (index, event) in events.enumerated() where bindings.lookupStarts[index] == nil {
            bindings.lookupStarts[index] = event.start
        }
        session.calendarLookupStart = bindings.lookupStarts.first ?? nil
        session.storeCalendarBindings(bindings)
        try LedgerStore.save(context)

        for (index, event) in events.enumerated() {
            let previous = bindings.identifiers[index]
            bindings.identifiers[index] = try upsert(event, previous.isEmpty ? nil : previous, bindings.lookupStarts[index])
            bindings.lookupStarts[index] = event.start
            if index == 0 { session.calendarLookupStart = event.start }
            session.storeCalendarBindings(bindings)
            try LedgerStore.save(context)
        }

        session.calendarSyncStatusRaw = "synced"
        try LedgerStore.save(context)
    }

    static func queueDeletion(of session: StudySession, in context: ModelContext) {
        let bindings = session.calendarBindings
        let ids = bindings.identifiers
        guard !ids.isEmpty || session.calendarLookupStart != nil else { return }
        let events = session.calendarExports
        for index in 0..<max(ids.count, bindings.lookupStarts.count, events.count) {
            let identifier = ids.indices.contains(index) && !ids[index].isEmpty ? ids[index] : nil
            let storedStart = bindings.lookupStarts.indices.contains(index) ? bindings.lookupStarts[index] : nil
            let currentStart = events.indices.contains(index) ? events[index].start : nil
            LedgerStore.queueCalendarDeletion(id: session.calendarMarker(for: index),
                                              identifier: identifier, lookup: storedStart ?? currentStart, in: context)
        }
    }
}
