import ActivityKit
import Foundation

struct StudyTimerAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var isPaused: Bool
        var timerStartDate: Date
        var accumulatedSeconds: Int
        var title: String?
        var subject: String?
        var confirmingSave: Bool?

        var pausedClockText: String {
            let seconds = max(0, accumulatedSeconds)
            return String(format: "%02d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        }
    }

    let sessionID: UUID

    init(sessionID: UUID) {
        self.sessionID = sessionID
    }

    private enum CodingKeys: String, CodingKey { case sessionID }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        // Pre-v0.0.9 activities have no session ID and are eligible for cleanup.
        sessionID = try data.decodeIfPresent(UUID.self, forKey: .sessionID)
            ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    }
}
