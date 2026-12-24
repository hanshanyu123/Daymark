import Foundation

struct ActiveTimerSnapshot: Codable, Equatable, Identifiable {
    var id = UUID()
    var startedAt: Date
    var runningSince: Date?
    var accumulatedSeconds: TimeInterval = 0
    var isPaused: Bool { runningSince == nil }
    var title: String
    var linkedActionItemId: UUID?
    var linkedGoalId: UUID?
    var categoryName: String
    var colorToken: String
    var recordEndedAt: Date?
    var segments: [FocusSegment] = []
    var draftNote = ""
    var freeTimerTarget: String?

    static let defaultTitle = "自由计时"

    init(id: UUID = UUID(), startedAt: Date, runningSince: Date?, accumulatedSeconds: TimeInterval = 0,
         title: String, linkedActionItemId: UUID?, linkedGoalId: UUID?, categoryName: String,
         colorToken: String, recordEndedAt: Date? = nil, segments: [FocusSegment] = [], draftNote: String = "", freeTimerTarget: String? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.runningSince = runningSince
        self.accumulatedSeconds = accumulatedSeconds
        self.title = title
        self.linkedActionItemId = linkedActionItemId
        self.linkedGoalId = linkedGoalId
        self.categoryName = categoryName
        self.colorToken = colorToken
        self.recordEndedAt = recordEndedAt
        self.segments = segments
        self.draftNote = draftNote
        self.freeTimerTarget = freeTimerTarget
    }

    private enum CodingKeys: String, CodingKey {
        case id, startedAt, runningSince, accumulatedSeconds, title, linkedActionItemId, linkedGoalId
        case categoryName, colorToken, recordEndedAt, segments, draftNote, freeTimerTarget
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        id = try data.decode(UUID.self, forKey: .id)
        startedAt = try data.decode(Date.self, forKey: .startedAt)
        runningSince = try data.decodeIfPresent(Date.self, forKey: .runningSince)
        accumulatedSeconds = try data.decode(TimeInterval.self, forKey: .accumulatedSeconds)
        title = try data.decode(String.self, forKey: .title)
        linkedActionItemId = try data.decodeIfPresent(UUID.self, forKey: .linkedActionItemId)
        linkedGoalId = try data.decodeIfPresent(UUID.self, forKey: .linkedGoalId)
        categoryName = try data.decode(String.self, forKey: .categoryName)
        colorToken = try data.decode(String.self, forKey: .colorToken)
        recordEndedAt = try data.decodeIfPresent(Date.self, forKey: .recordEndedAt)
        segments = try data.decodeIfPresent([FocusSegment].self, forKey: .segments) ?? []
        draftNote = try data.decodeIfPresent(String.self, forKey: .draftNote) ?? ""
        freeTimerTarget = try data.decodeIfPresent(String.self, forKey: .freeTimerTarget)

        // Earlier versions persisted elapsed time and no boundaries for completed work.
        if !data.contains(.segments), accumulatedSeconds >= 1 {
            let estimatedEnd = startedAt.addingTimeInterval(accumulatedSeconds)
            segments = [FocusSegment(start: startedAt, end: min(estimatedEnd, runningSince ?? recordEndedAt ?? estimatedEnd))]
        }
    }

    var customFreeTitle: String? {
        let name = title.ledgerTrimmed
        return linkedActionItemId == nil && !name.isEmpty && name != Self.defaultTitle ? name : nil
    }

    func resolvedNote(_ enteredNote: String, assignedToTask: Bool) -> String {
        let note = enteredNote.ledgerTrimmed
        if note.isEmpty && assignedToTask { return customFreeTitle ?? "" }
        return note
    }

    func elapsed(at date: Date) -> TimeInterval {
        accumulatedSeconds + (runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    mutating func pause(at date: Date) {
        guard let runningSince else { return }
        if date > runningSince { segments.append(FocusSegment(start: runningSince, end: date)) }
        accumulatedSeconds = elapsed(at: date)
        self.runningSince = nil
    }

    mutating func resume(at date: Date) {
        guard isPaused else { return }
        recordEndedAt = nil
        runningSince = date
    }
}

struct TimerSnapshotStorage {
    let defaults: UserDefaults
    let key = "studyledger.activeTimer"

    func load() -> ActiveTimerSnapshot? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ActiveTimerSnapshot.self, from: data)
    }

    func save(_ snapshot: ActiveTimerSnapshot?) {
        if let snapshot, let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
