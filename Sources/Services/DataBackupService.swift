import Foundation

@MainActor
enum DataBackupService {
    static func write(goals: [Goal], actions: [ActionItem], sessions: [StudySession],
                      reviews: [WeeklyReview], deletions: [PendingCalendarDeletion], templates: [WeeklyTemplate],
                      defaults: UserDefaults = .standard) throws -> URL {
        func fields(_ values: [String: Any?]) -> [String: Any] {
            values.mapValues { $0 ?? NSNull() }
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ value: Date?) -> String? { value.map(formatter.string(from:)) }
        func object(_ value: some Encodable) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }
        let data: [String: Any] = [
            "schemaVersion": 4, "exportedAt": formatter.string(from: .now),
            "subjects": try object(SubjectStore(defaults: defaults).subjects),
            "focusPreferences": try object(BackupFocusPreferences(defaults: defaults)),
            "calendarPreferences": try object(BackupCalendarPreferences(defaults: defaults)),
            "goals": goals.map { goal in
                fields(["id": goal.id.uuidString, "title": goal.title, "notes": goal.notes,
                        "categoryName": goal.categoryName, "colorToken": goal.colorToken,
                        "targetMinutes": goal.targetMinutes, "deadline": date(goal.deadline),
                        "isArchived": goal.isArchived, "createdAt": date(goal.createdAt), "isSample": goal.isSample,
                        "milestones": goal.milestones.map {
                            fields(["id": $0.id.uuidString, "title": $0.title, "isCompleted": $0.isCompleted,
                                    "sortOrder": $0.sortOrder, "completedAt": date($0.completedAt)])
                        }])
            },
            "weeklyTemplates": templates.map {
                fields(["id": $0.id.uuidString, "title": $0.title, "categoryName": $0.categoryName,
                        "colorToken": $0.colorToken, "trackingKindRaw": $0.trackingKindRaw,
                        "targetValue": $0.targetValue, "dailyTargetMinutes": $0.dailyTargetMinutes,
                        "importedTimerEnabled": $0.importedTimerEnabled,
                        "notes": $0.notes, "goalId": $0.goalId?.uuidString, "sortOrder": $0.sortOrder,
                        "isSample": $0.isSample])
            },
            "actions": actions.map { item in
                fields(["id": item.id.uuidString, "title": item.title, "notes": item.notes,
                        "categoryName": item.categoryName, "colorToken": item.colorToken,
                        "scopeRaw": item.scopeRaw, "weekKey": item.weekKey, "scheduledDay": date(item.scheduledDay),
                        "trackingKindRaw": item.trackingKindRaw, "targetValue": item.targetValue,
                        "dailyTargetMinutes": item.dailyTargetMinutes, "weeklyTemplateId": item.weeklyTemplateId?.uuidString,
                        "isCompleted": item.isCompleted, "hasSchedule": item.hasSchedule, "isAllDay": item.isAllDay,
                        "scheduledStart": date(item.scheduledStart), "scheduledEnd": date(item.scheduledEnd),
                        "calendarEventIdentifier": item.calendarEventIdentifier,
                        "calendarLookupStart": date(item.calendarLookupStart),
                        "calendarSyncStatusRaw": item.calendarSyncStatusRaw, "goalId": item.goal?.id.uuidString,
                        "sortOrder": item.sortOrder, "createdAt": date(item.createdAt), "isArchived": item.isArchived,
                        "isSample": item.isSample, "rolledFromId": item.rolledFromId?.uuidString])
            },
            "sessions": sessions.map { session in
                fields(["id": session.id.uuidString, "title": session.title, "summary": session.summary,
                        "categoryName": session.categoryName, "colorToken": session.colorToken,
                        "startedAt": date(session.startedAt), "endedAt": date(session.endedAt),
                        "durationSeconds": session.durationSeconds, "countDelta": session.countDelta,
                        "sourceRaw": session.sourceRaw, "weekKey": session.weekKey,
                        "actionItemId": session.actionItemId?.uuidString, "goalId": session.goalId?.uuidString,
                        "calendarEventIdentifier": session.calendarEventIdentifier,
                        "calendarLookupStart": date(session.calendarLookupStart),
                        "calendarSyncStatusRaw": session.calendarSyncStatusRaw, "createdAt": date(session.createdAt),
                        "isSample": session.isSample, "importedEntryId": session.importedEntryId,
                        "segmentsJSON": session.segmentsJSON, "calendarEventIdentifiersJSON": session.calendarEventIdentifiersJSON])
            },
            "reviews": reviews.map {
                fields(["id": $0.id.uuidString, "weekKey": $0.weekKey, "highlights": $0.highlights,
                        "blockers": $0.blockers, "nextWeekFocus": $0.nextWeekFocus,
                        "completedAt": date($0.completedAt), "updatedAt": date($0.updatedAt)])
            },
            "pendingCalendarDeletions": deletions.map {
                fields(["ownerId": $0.ownerId.uuidString, "identifier": $0.identifier,
                        "lookupStart": date($0.lookupStart)])
            }
        ]
        return try ExportFile.write(JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]),
                                    named: "Daymark-备份.json")
    }
}

enum ExportFile {
    static func write(_ data: Data, named filename: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StudyLedgerExports", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }
}
