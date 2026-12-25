import Foundation
import SwiftData

struct BackupFocusPreferences: Codable {
    let hideSeconds: Bool?
    let liveActivityEnabled: Bool
    let calendarSplitThresholdMinutes: Int
    let defaultFreeTimerTarget: String
    let goalCompletionFeedback: Bool

    @MainActor init(defaults: UserDefaults) {
        let preferences = FocusPreferences(defaults: defaults)
        hideSeconds = preferences.hideSeconds
        liveActivityEnabled = preferences.liveActivityEnabled
        calendarSplitThresholdMinutes = preferences.calendarSplitThresholdMinutes
        defaultFreeTimerTarget = preferences.defaultFreeTimerTarget
        goalCompletionFeedback = preferences.goalCompletionFeedback
    }

    var values: [String: Any] {
        var result: [String: Any] = [FocusPreferences.liveActivityEnabledKey: liveActivityEnabled,
         FocusPreferences.calendarSplitThresholdMinutesKey: calendarSplitThresholdMinutes,
         FocusPreferences.defaultFreeTimerTargetKey: defaultFreeTimerTarget,
         FocusPreferences.goalCompletionFeedbackKey: goalCompletionFeedback]
        if let hideSeconds { result[FocusPreferences.hideSecondsKey] = hideSeconds }
        return result
    }
}

struct BackupCalendarPreferences: Codable {
    let planCalendarId: String
    let recordsCalendarId: String
    let fitnessCalendarId: String
    let autoPlan: Bool
    let autoRecords: Bool

    init(defaults: UserDefaults) {
        planCalendarId = defaults.string(forKey: "calendar.plan") ?? ""
        recordsCalendarId = defaults.string(forKey: "calendar.records") ?? ""
        fitnessCalendarId = defaults.string(forKey: "studyledger.calendar.fitness") ?? ""
        autoPlan = defaults.object(forKey: "calendar.autoPlan") as? Bool ?? true
        autoRecords = defaults.object(forKey: "calendar.autoRecords") as? Bool ?? true
    }
}

struct LedgerBackup: Decodable, Identifiable {
    var id: Int { schemaVersion }
    let schemaVersion: Int
    let goals: [GoalEntry]
    let weeklyTemplates: [TemplateEntry]
    let actions: [ActionEntry]
    let sessions: [SessionEntry]
    let reviews: [ReviewEntry]
    let subjects: [SubjectItem]?
    let focusPreferences: BackupFocusPreferences?
    let calendarPreferences: BackupCalendarPreferences?

    struct GoalEntry: Decodable, Identifiable {
        let id: UUID
        let title, notes, categoryName, colorToken: String
        let targetMinutes: Int?
        let deadline: Date?
        let isArchived: Bool
        let createdAt: Date
        let isSample: Bool
        let milestones: [MilestoneEntry]
    }

    struct MilestoneEntry: Decodable, Identifiable {
        let id: UUID
        let title: String
        let isCompleted: Bool
        let sortOrder: Int
        let completedAt: Date?
    }

    struct TemplateEntry: Decodable, Identifiable {
        let id: UUID
        let title, categoryName, colorToken, trackingKindRaw: String
        let targetValue: Int
        let dailyTargetMinutes: Int?
        let importedTimerEnabled: Bool?
        let notes: String
        let goalId: UUID?
        let sortOrder: Int
        let isSample: Bool
    }

    struct ActionEntry: Decodable, Identifiable {
        let id: UUID
        let title, notes, categoryName, colorToken, scopeRaw, weekKey: String
        let scheduledDay: Date?
        let trackingKindRaw: String
        let targetValue: Int
        let dailyTargetMinutes: Int?
        let weeklyTemplateId: UUID?
        let isCompleted, hasSchedule, isAllDay: Bool
        let scheduledStart, scheduledEnd: Date?
        let goalId: UUID?
        let sortOrder: Int
        let createdAt: Date
        let isArchived, isSample: Bool
        let rolledFromId: UUID?
    }

    struct SessionEntry: Decodable, Identifiable {
        let id: UUID
        let title, summary, categoryName, colorToken: String
        let startedAt, endedAt: Date
        let durationSeconds, countDelta: Int
        let sourceRaw, weekKey: String
        let actionItemId, goalId: UUID?
        let createdAt: Date
        let isSample: Bool
        let importedEntryId: String?
        let segmentsJSON: String
    }

    struct ReviewEntry: Decodable, Identifiable {
        let id: UUID
        let weekKey, highlights, blockers, nextWeekFocus: String
        let completedAt: Date?
        let updatedAt: Date
    }
}

extension DataBackupService {
    private static let maximumSortOrder = 1_000_000
    static func read(_ data: Data) throws -> LedgerBackup {
        struct Header: Decodable { let schemaVersion: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).schemaVersion
        guard version == 3 || version == 4 else { throw BackupRestoreError.unsupportedVersion }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let wholeSeconds = Date.ISO8601FormatStyle()
        decoder.dateDecodingStrategy = .custom {
            let value = try $0.singleValueContainer().decode(String.self)
            guard let date = (try? fractional.parse(value)) ?? (try? wholeSeconds.parse(value)) else {
                throw BackupRestoreError.invalidData
            }
            return date
        }
        let backup = try decoder.decode(LedgerBackup.self, from: data)
        try validate(backup)
        return backup
    }

    static func restore(_ backup: LedgerBackup, in context: ModelContext,
                        defaults: UserDefaults = .standard, weeks: WeekCalculator = .init()) throws {
        try validate(backup)
        guard !context.hasChanges else { throw BackupRestoreError.unsavedChanges }
        let unchanged = defaults.bool(forKey: SampleDataSeeder.migrationKey)
            ? try Presets(weeks: weeks).unchangedIDs(in: context) : UnchangedPresetIDs()
        let preferences = try preferenceChanges(for: backup, defaults: defaults)
        let originals = preferences.keys.map { ($0, defaults.object(forKey: $0)) }

        do {
            let goals = try mergeGoals(backup.goals, in: context)
            let templateIDs = try mergeTemplates(backup.weeklyTemplates, unchanged: unchanged.templates, in: context)
            let actionIDs = try mergeActions(backup.actions, goals: goals, templateIDs: templateIDs, unchanged: unchanged.actions, in: context)
            try mergeSessions(backup.sessions, actionIDs: actionIDs, unchanged: unchanged.sessions, weeks: weeks,
                              dateTolerance: backup.schemaVersion == 3 ? 1 : 0.002, in: context)
            try mergeReviews(backup.reviews, in: context)
            // All work is synchronous on the main actor. Apply preferences before the
            // single database commit so any thrown error can restore both stores.
            for (key, value) in preferences {
                defaults.set(value, forKey: key)
                guard let value = value as? NSObject, value.isEqual(defaults.object(forKey: key)) else {
                    throw BackupRestoreError.preferenceWriteFailed
                }
            }
            try LedgerStore.save(context)
        } catch {
            context.rollback()
            for (key, oldValue) in originals { defaults.set(oldValue, forKey: key) }
            throw error
        }
    }

    private static func validate(_ backup: LedgerBackup) throws {
        func unique<T: Hashable>(_ values: [T]) -> Bool { Set(values).count == values.count }
        let orders = 0...maximumSortOrder
        let targets = 0...1_000_000
        let seconds = 0...100_000_000
        func validTarget(_ value: Int, daily: Int?, order: Int) -> Bool {
            targets.contains(value) && (daily.map { targets.contains($0) } ?? true) && orders.contains(order)
        }
        guard [3, 4].contains(backup.schemaVersion),
              backup.schemaVersion == 3 || (backup.subjects != nil && backup.focusPreferences != nil && backup.calendarPreferences != nil),
              unique(backup.goals.map(\.id)), unique(backup.goals.flatMap(\.milestones).map(\.id)),
              unique(backup.weeklyTemplates.map(\.id)), unique(backup.actions.map(\.id)),
              unique(backup.sessions.map(\.id)), unique(backup.reviews.map(\.id)),
              unique(backup.reviews.map(\.weekKey)), unique((backup.subjects ?? []).map(\.id)),
              (backup.subjects ?? []).allSatisfy({ !$0.name.ledgerTrimmed.isEmpty && orders.contains($0.sortOrder) }),
              backup.goals.allSatisfy({ goal in
                  (goal.targetMinutes.map { targets.contains($0) } ?? true) &&
                  goal.milestones.allSatisfy { orders.contains($0.sortOrder) }
              }),
              backup.focusPreferences.map({ FocusPreferences.allowedCalendarSplitThresholds.contains($0.calendarSplitThresholdMinutes) }) ?? true,
              backup.actions.allSatisfy({
                  ActionScope(rawValue: $0.scopeRaw) != nil && TrackingKind(rawValue: $0.trackingKindRaw) != nil &&
                  validTarget($0.targetValue, daily: $0.dailyTargetMinutes, order: $0.sortOrder) && !$0.weekKey.isEmpty
              }),
              backup.weeklyTemplates.allSatisfy({
                  TrackingKind(rawValue: $0.trackingKindRaw) != nil &&
                  validTarget($0.targetValue, daily: $0.dailyTargetMinutes, order: $0.sortOrder)
              }),
              backup.sessions.allSatisfy({ record in
                  seconds.contains(record.durationSeconds) && seconds.contains(record.countDelta) &&
                  (0...Double(seconds.upperBound)).contains(record.endedAt.timeIntervalSince(record.startedAt)) &&
                  StoredFocusSegments.isValid(record.segmentsJSON, start: record.startedAt, end: record.endedAt,
                                              dateTolerance: backup.schemaVersion == 3 ? 1 : 0.002)
              })
        else { throw BackupRestoreError.invalidData }
    }

    private static func preferenceChanges(for backup: LedgerBackup, defaults: UserDefaults) throws -> [String: Any] {
        guard backup.schemaVersion == 4, let incoming = backup.subjects,
              let focus = backup.focusPreferences, let calendar = backup.calendarPreferences else { return [:] }
        var changes = focus.values
        // Calendar identifiers belong to the device. Keep the user's local selections.
        changes["calendar.autoPlan"] = calendar.autoPlan
        changes["calendar.autoRecords"] = calendar.autoRecords
        var subjects = SubjectStore(defaults: defaults).subjects
        var ids = Set(subjects.map(\.id))
        let localOwners = Set(subjects.map { $0.ownerKey.lowercased() })
        for var item in incoming.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard ids.insert(item.id).inserted else { continue }
            let group = subjects.filter { $0.ownerKey.compare(item.ownerKey, options: .caseInsensitive) == .orderedSame }
            guard !group.contains(where: { $0.name.compare(item.name, options: .caseInsensitive) == .orderedSame }) else { continue }
            if localOwners.contains(item.ownerKey.lowercased()), let lastOrder = group.map(\.sortOrder).max() {
                let (next, overflow) = lastOrder.addingReportingOverflow(1)
                guard !overflow, next <= maximumSortOrder else { throw BackupRestoreError.invalidData }
                item.sortOrder = next
            }
            subjects.append(item)
        }
        changes[SubjectStore.storageKey] = try JSONEncoder().encode(subjects)
        return changes
    }

    private static func mergeGoals(_ entries: [LedgerBackup.GoalEntry], in context: ModelContext) throws -> [UUID: Goal] {
        var goals: [UUID: Goal] = [:]
        for goal in try context.fetch(FetchDescriptor<Goal>()) { goals[goal.id] = goal }
        var milestones = Set(try context.fetch(FetchDescriptor<GoalMilestone>()).map(\.id))
        for entry in entries {
            let goal: Goal
            if let local = goals[entry.id] {
                goal = local
            } else {
                goal = Goal(title: entry.title, notes: entry.notes, categoryName: entry.categoryName,
                            targetMinutes: entry.targetMinutes, deadline: entry.deadline)
                goal.id = entry.id
                goal.colorToken = entry.colorToken
                goal.isArchived = entry.isArchived
                goal.createdAt = entry.createdAt
                goal.isSample = entry.isSample
                context.insert(goal)
                goals[entry.id] = goal
            }
            for part in entry.milestones where milestones.insert(part.id).inserted {
                let milestone = GoalMilestone(title: part.title, sortOrder: part.sortOrder)
                milestone.id = part.id
                milestone.isCompleted = part.isCompleted
                milestone.completedAt = part.completedAt
                context.insert(milestone)
                milestone.goal = goal
            }
        }
        return goals
    }

    private struct TaskIdentity: Hashable {
        let title: String
        let kind: String

        init(_ title: String, _ kind: String) {
            self.title = title.ledgerTrimmed.lowercased()
            self.kind = kind
        }
    }

    private struct UnchangedPresetIDs {
        var templates: Set<UUID> = []
        var actions: Set<UUID> = []
        var sessions: Set<UUID> = []
    }

    @MainActor
    private struct Presets {
        let container: ModelContainer
        let templates: [TaskIdentity: WeeklyTemplate]
        let actions: [ActionItem]
        let sessions: [String: StudySession]

        init(weeks: WeekCalculator) throws {
            container = try ModelContainer(for: Goal.self, GoalMilestone.self, ActionItem.self, StudySession.self,
                                           WeeklyReview.self, PendingCalendarDeletion.self, WeeklyTemplate.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            guard let url = Bundle.main.url(forResource: "InitialHistory", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let context = container.mainContext
            let history = try ChengzhangImporter.decode(Data(contentsOf: url))
            _ = try ChengzhangImporter.apply(history, in: context, weeks: weeks)
            templates = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<WeeklyTemplate>()).map {
                (TaskIdentity($0.title, $0.trackingKindRaw), $0)
            })
            actions = try context.fetch(FetchDescriptor<ActionItem>())
            sessions = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<StudySession>()).compactMap { session in
                session.importedEntryId.map { ($0, session) }
            })
        }

        func unchangedIDs(in context: ModelContext) throws -> UnchangedPresetIDs {
            let localTemplates = try context.fetch(FetchDescriptor<WeeklyTemplate>())
            let localActions = try context.fetch(FetchDescriptor<ActionItem>())
            let localSessions = try context.fetch(FetchDescriptor<StudySession>())
            let templatesByID = Dictionary(uniqueKeysWithValues: localTemplates.map { ($0.id, $0) })
            let actionsByID = Dictionary(uniqueKeysWithValues: localActions.map { ($0.id, $0) })
            return UnchangedPresetIDs(
                templates: Set(localTemplates.filter { canUpdate($0) }.map(\.id)),
                actions: Set(localActions.filter { item in
                    canUpdate(item, template: item.weeklyTemplateId.flatMap { templatesByID[$0] })
                }.map(\.id)),
                sessions: Set(localSessions.filter { canUpdate($0, actionsByID: actionsByID) }.map(\.id))
            )
        }

        func action(matching item: ActionItem) -> ActionItem? {
            let key = TaskIdentity(item.title, item.trackingKindRaw)
            return actions.first { $0.weekKey == item.weekKey && TaskIdentity($0.title, $0.trackingKindRaw) == key }
                ?? templates[key]?.makeAction(weekKey: item.weekKey, in: container.mainContext)
        }

        func canUpdate(_ template: WeeklyTemplate) -> Bool {
            guard let seed = templates[TaskIdentity(template.title, template.trackingKindRaw)] else { return false }
            return template.title == seed.title && template.categoryName == seed.categoryName && template.colorToken == seed.colorToken
                && template.targetValue == seed.targetValue && template.dailyTargetMinutes == seed.dailyTargetMinutes
                && template.importedTimerEnabled == seed.importedTimerEnabled && template.notes == seed.notes
                && template.goalId == seed.goalId && template.sortOrder == seed.sortOrder && template.isSample == seed.isSample
        }

        func canUpdate(_ item: ActionItem, template: WeeklyTemplate?) -> Bool {
            guard let seed = action(matching: item), item.scope == .week,
                  let template, templates[TaskIdentity(template.title, template.trackingKindRaw)]?.id == seed.weeklyTemplateId
            else { return false }
            return item.title == seed.title && item.categoryName == seed.categoryName && item.colorToken == seed.colorToken
                && item.targetValue == seed.targetValue && item.dailyTargetMinutes == seed.dailyTargetMinutes
                && item.notes == seed.notes && item.sortOrder == seed.sortOrder && item.isSample == seed.isSample
                && item.goal == nil && item.rolledFromId == nil && !item.isArchived && !item.isCompleted
                && !item.hasSchedule && !item.isAllDay && item.scheduledDay == nil
                && item.scheduledStart == nil && item.scheduledEnd == nil
        }

        func canUpdate(_ session: StudySession, actionsByID: [UUID: ActionItem]) -> Bool {
            guard let importedID = session.importedEntryId, let seed = sessions[importedID],
                  let id = session.actionItemId, let action = actionsByID[id],
                  let seedAction = actions.first(where: { $0.id == seed.actionItemId }),
                  action.weekKey == seedAction.weekKey,
                  TaskIdentity(action.title, action.trackingKindRaw) == TaskIdentity(seedAction.title, seedAction.trackingKindRaw)
            else { return false }
            return session.title == seed.title && session.summary == seed.summary && session.categoryName == seed.categoryName
                && session.colorToken == seed.colorToken && session.sourceRaw == seed.sourceRaw
                && session.startedAt == seed.startedAt && session.endedAt == seed.endedAt && session.weekKey == seed.weekKey
                && session.durationSeconds == seed.durationSeconds && session.countDelta == seed.countDelta
                && session.goalId == seed.goalId && session.segmentsJSON == seed.segmentsJSON && session.isSample == seed.isSample
        }
    }

    private static func mergeTemplates(_ entries: [LedgerBackup.TemplateEntry], unchanged: Set<UUID>,
                                       in context: ModelContext) throws -> [UUID: UUID] {
        let existing = try context.fetch(FetchDescriptor<WeeklyTemplate>())
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        let byTask = Dictionary(grouping: existing) { TaskIdentity($0.title, $0.trackingKindRaw) }
        var ids: [UUID: UUID] = [:]
        var inserted: [TaskIdentity: WeeklyTemplate] = [:]
        for entry in entries {
            let key = TaskIdentity(entry.title, entry.trackingKindRaw)
            let matches = byTask[key] ?? []
            let local = byID[entry.id] ?? (matches.count == 1 ? matches.first : nil)
            if let local {
                ids[entry.id] = local.id
                if unchanged.contains(local.id) { apply(entry, to: local) }
                continue
            }
            if let added = inserted[key] {
                ids[entry.id] = added.id
                continue
            }
            let template = WeeklyTemplate(title: entry.title, categoryName: entry.categoryName,
                                          kind: TrackingKind(rawValue: entry.trackingKindRaw) ?? .check,
                                          target: entry.targetValue)
            template.id = entry.id
            apply(entry, to: template)
            context.insert(template)
            inserted[key] = template
            ids[entry.id] = template.id
        }
        return ids
    }

    private static func apply(_ entry: LedgerBackup.TemplateEntry, to template: WeeklyTemplate) {
        template.title = entry.title
        template.categoryName = entry.categoryName
        template.colorToken = entry.colorToken
        template.trackingKindRaw = entry.trackingKindRaw
        template.targetValue = entry.targetValue
        template.dailyTargetMinutes = entry.dailyTargetMinutes
        template.importedTimerEnabled = entry.importedTimerEnabled
        template.notes = entry.notes
        template.goalId = entry.goalId
        template.sortOrder = entry.sortOrder
        template.isSample = entry.isSample
    }

    private static func mergeActions(_ entries: [LedgerBackup.ActionEntry], goals: [UUID: Goal],
                                     templateIDs: [UUID: UUID], unchanged: Set<UUID>, in context: ModelContext) throws -> [UUID: UUID] {
        let existing = try context.fetch(FetchDescriptor<ActionItem>())
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var byWeek = Dictionary(grouping: existing, by: \.weekKey)
        var ids: [UUID: UUID] = [:]
        var changes: [(ActionItem, UUID?)] = []
        for entry in entries {
            let templateID = entry.weeklyTemplateId.map { templateIDs[$0] ?? $0 }
            var match = byID[entry.id]
            if match == nil, entry.scopeRaw == ActionScope.week.rawValue {
                let sameKind = (byWeek[entry.weekKey] ?? []).filter {
                    $0.scope == .week && $0.trackingKindRaw == entry.trackingKindRaw
                }
                let sameTemplate = sameKind.filter { templateID != nil && $0.weeklyTemplateId == templateID }
                let sameName = sameKind.filter {
                    TaskIdentity($0.title, $0.trackingKindRaw) == TaskIdentity(entry.title, entry.trackingKindRaw) &&
                    ($0.weeklyTemplateId == nil || templateID == nil || $0.weeklyTemplateId == templateID)
                }
                let matches = sameTemplate.isEmpty ? sameName : sameTemplate
                if matches.count == 1 { match = matches.first }
            }
            if let item = match {
                ids[entry.id] = item.id
                guard unchanged.contains(item.id) else { continue }
                apply(entry, to: item, templateID: templateID, goals: goals)
                changes.append((item, entry.rolledFromId))
                continue
            }

            let item = ActionItem(title: entry.title, scope: ActionScope(rawValue: entry.scopeRaw) ?? .today,
                                  weekKey: entry.weekKey, trackingKind: TrackingKind(rawValue: entry.trackingKindRaw) ?? .check)
            item.id = entry.id
            item.createdAt = entry.createdAt
            context.insert(item)
            apply(entry, to: item, templateID: templateID, goals: goals)
            changes.append((item, entry.rolledFromId))
            byWeek[item.weekKey, default: []].append(item)
            ids[entry.id] = item.id
        }
        for (item, rolledFromID) in changes {
            item.rolledFromId = rolledFromID.map { ids[$0] ?? $0 }
        }
        return ids
    }

    private static func apply(_ entry: LedgerBackup.ActionEntry, to item: ActionItem,
                              templateID: UUID?, goals: [UUID: Goal]) {
        item.title = entry.title
        item.notes = entry.notes
        item.categoryName = entry.categoryName
        item.colorToken = entry.colorToken
        item.scopeRaw = entry.scopeRaw
        item.weekKey = entry.weekKey
        item.scheduledDay = entry.scheduledDay
        item.trackingKindRaw = entry.trackingKindRaw
        item.targetValue = entry.targetValue
        item.dailyTargetMinutes = entry.dailyTargetMinutes
        item.weeklyTemplateId = templateID
        item.isCompleted = entry.isCompleted
        item.hasSchedule = entry.hasSchedule
        item.isAllDay = entry.isAllDay
        item.scheduledStart = entry.scheduledStart
        item.scheduledEnd = entry.scheduledEnd
        item.isArchived = entry.isArchived
        item.isSample = entry.isSample
        item.sortOrder = entry.sortOrder
        item.goal = entry.goalId.flatMap { goals[$0] }
    }

    private struct CheckInDay: Hashable {
        let actionID: UUID
        let day: Date
    }

    private static func mergeSessions(_ entries: [LedgerBackup.SessionEntry], actionIDs: [UUID: UUID],
                                      unchanged: Set<UUID>, weeks: WeekCalculator, dateTolerance: TimeInterval,
                                      in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<StudySession>())
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var byImportedID: [String: StudySession] = [:]
        var checkIns: [CheckInDay: Int] = [:]
        func checkInDay(_ id: UUID?, _ date: Date, _ delta: Int) -> CheckInDay? {
            guard delta > 0, let id else { return nil }
            return CheckInDay(actionID: id, day: weeks.calendar.startOfDay(for: date))
        }
        for session in existing {
            if let id = session.importedEntryId?.ledgerTrimmed, !id.isEmpty, byImportedID[id] == nil {
                byImportedID[id] = session
            }
            if let day = checkInDay(session.actionItemId, session.startedAt, session.countDelta) {
                checkIns[day, default: 0] += 1
            }
        }
        for entry in entries.sorted(by: {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.id.uuidString < $1.id.uuidString
        }) {
            let importedID = entry.importedEntryId?.ledgerTrimmed
            let local = byID[entry.id] ?? importedID.flatMap { byImportedID[$0] }
            let actionID = entry.actionItemId.map { actionIDs[$0] ?? $0 }
            let session: StudySession
            if let local {
                guard unchanged.contains(local.id), local.importedEntryId == entry.importedEntryId else { continue }
                if let prior = checkInDay(local.actionItemId, local.startedAt, local.countDelta) {
                    checkIns[prior, default: 0] -= 1
                }
                session = local
            } else {
                session = StudySession(id: entry.id, title: entry.title, summary: entry.summary,
                                       categoryName: entry.categoryName, startedAt: entry.startedAt, endedAt: entry.endedAt,
                                       durationSeconds: entry.durationSeconds, source: .manual)
                session.createdAt = entry.createdAt
                context.insert(session)
                if let importedID, !importedID.isEmpty { byImportedID[importedID] = session }
            }

            // ISO8601 export rounds timestamps. Keep exact seed times unless the backup really moved the entry.
            let sameTimes = abs(session.startedAt.timeIntervalSince(entry.startedAt)) < dateTolerance
                && abs(session.endedAt.timeIntervalSince(entry.endedAt)) < dateTolerance
            if !sameTimes {
                session.startedAt = entry.startedAt
                session.endedAt = entry.endedAt
            }
            let day = checkInDay(actionID, session.startedAt, entry.countDelta)
            let isDuplicateCheckIn = day.map { checkIns[$0, default: 0] > 0 } ?? false
            session.actionItemId = actionID
            session.goalId = entry.goalId
            session.title = entry.title
            session.summary = entry.summary
            session.categoryName = entry.categoryName
            session.colorToken = entry.colorToken
            session.durationSeconds = entry.durationSeconds
            session.countDelta = isDuplicateCheckIn ? 0 : entry.countDelta
            session.sourceRaw = entry.sourceRaw
            session.weekKey = entry.weekKey
            session.isSample = entry.isSample
            session.importedEntryId = entry.importedEntryId
            session.segmentsJSON = entry.segmentsJSON
            if let day, session.countDelta > 0 { checkIns[day, default: 0] += 1 }
        }
    }

    private static func mergeReviews(_ entries: [LedgerBackup.ReviewEntry], in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<WeeklyReview>())
        let ids = Set(existing.map(\.id))
        let byWeek = Dictionary(uniqueKeysWithValues: existing.map { ($0.weekKey, $0) })
        func hasText(_ values: String...) -> Bool {
            values.contains { !$0.ledgerTrimmed.isEmpty }
        }
        for entry in entries {
            let local = byWeek[entry.weekKey]
            if ids.contains(entry.id), local?.id != entry.id { continue }
            let review: WeeklyReview
            if let local {
                guard !hasText(local.highlights, local.blockers, local.nextWeekFocus),
                      hasText(entry.highlights, entry.blockers, entry.nextWeekFocus)
                else { continue }
                review = local
            } else {
                review = WeeklyReview(weekKey: entry.weekKey)
                review.id = entry.id
                context.insert(review)
            }
            review.highlights = entry.highlights
            review.blockers = entry.blockers
            review.nextWeekFocus = entry.nextWeekFocus
            review.completedAt = entry.completedAt
            review.updatedAt = entry.updatedAt
        }
    }
}

private enum BackupRestoreError: LocalizedError {
    case unsupportedVersion, invalidData, unsavedChanges, preferenceWriteFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: return "此备份版本无法读取。请选择Daymark导出的 v3 或 v4 备份。"
        case .invalidData: return "备份含重复标识或无效数据，无法恢复。"
        case .unsavedChanges: return "本机还有未保存的改动，请先完成保存再重试。"
        case .preferenceWriteFailed: return "偏好写入失败，已撤回本次恢复。"
        }
    }
}
