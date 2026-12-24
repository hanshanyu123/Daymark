import Foundation
import SwiftData

@MainActor
enum LedgerModelContainer {
    private(set) static var result = open()

    static func retry() -> Result<ModelContainer, Error> {
        result = open()
        return result
    }

    private static func open() -> Result<ModelContainer, Error> {
        Result {
            try ModelContainer(
                for: Goal.self,
                GoalMilestone.self,
                ActionItem.self,
                StudySession.self,
                WeeklyReview.self,
                PendingCalendarDeletion.self,
                WeeklyTemplate.self
            )
        }
    }

    static func diagnostic(for error: Error) -> String {
        let error = error as NSError
        // Only expose a system domain and numeric code. Error descriptions can contain file paths.
        let domain = ["NSCocoaErrorDomain", "NSPOSIXErrorDomain", "SwiftData.SwiftDataError"]
            .contains(error.domain) ? error.domain : "SwiftData"
        return "\(domain) (\(error.code))"
    }
}
