import Foundation

enum DefaultTaskLinker {
    static func defaultStudyAction(for date: Date, in actions: [ActionItem],
                                   preferredTarget: String = "",
                                   weeks: WeekCalculator = .init()) -> ActionItem? {
        let trimmed = preferredTarget.ledgerTrimmed
        if trimmed == FocusPreferences.noAutoAttributionToken {
            return nil
        }
        let targetTitle = trimmed.isEmpty ? "学习" : trimmed
        let fallback = trimmed.isEmpty ? nil : "学习"
        return preferredAction(in: actions, weekKey: weeks.key(for: date), kind: .duration,
                               title: targetTitle, fallbackTitle: fallback)
    }

    static func recordAction(for selected: ActionItem?, on date: Date, in actions: [ActionItem],
                             weeks: WeekCalculator = .init()) -> ActionItem? {
        guard let selected else { return nil }
        let key = weeks.key(for: date)
        if !selected.isArchived, selected.weekKey == key { return selected }
        guard let templateID = selected.weeklyTemplateId else { return nil }
        return actions.first {
            !$0.isArchived && $0.weekKey == key && $0.weeklyTemplateId == templateID && $0.trackingKind == selected.trackingKind
        }
    }

    static func recordLink(for session: StudySession?, selectedID: UUID?, on date: Date,
                           in actions: [ActionItem], weeks: WeekCalculator = .init())
        -> (action: ActionItem?, actionID: UUID?, goalID: UUID?, weekKey: String, keepsOriginal: Bool) {
        let selected = actions.first { $0.id == selectedID }
        let key = weeks.key(for: date)
        if let session, selectedID == session.actionItemId, key == weeks.key(for: session.startedAt) {
            return (selected, session.actionItemId, session.goalId, session.weekKey, true)
        }
        let resolved = recordAction(for: selected, on: date, in: actions, weeks: weeks)
        return (resolved, resolved?.id, resolved?.goal?.id, key, false)
    }

    static func timerAction(for snapshot: ActiveTimerSnapshot, in actions: [ActionItem],
                            preferredTarget: String, weeks: WeekCalculator = .init()) -> ActionItem? {
        if let id = snapshot.linkedActionItemId {
            return recordAction(for: actions.first { $0.id == id }, on: snapshot.startedAt, in: actions, weeks: weeks)
        }
        return defaultStudyAction(for: snapshot.startedAt, in: actions, preferredTarget: preferredTarget, weeks: weeks)
    }

    static func replacement(for session: StudySession, in actions: [ActionItem],
                            weeks: WeekCalculator = .init()) -> ActionItem? {
        if session.durationSeconds > 0 {
            return preferredAction(in: actions, weekKey: session.weekKey, kind: .duration,
                                   title: session.title.ledgerTrimmed, fallbackTitle: "学习")
                ?? defaultStudyAction(for: session.startedAt, in: actions, weeks: weeks)
        }
        if session.countDelta > 0 {
            return preferredAction(in: actions, weekKey: session.weekKey, kind: .count,
                                   title: session.title.ledgerTrimmed, allowFallback: false)
        }
        return nil
    }

    static func link(_ session: StudySession, to target: ActionItem) {
        let previousTitle = session.title.ledgerTrimmed
        let note = session.summary.ledgerTrimmed
        let genericTitles = ["", ActiveTimerSnapshot.defaultTitle, "学习记录", target.title]
        if !genericTitles.contains(previousTitle), note != previousTitle, !note.hasPrefix(previousTitle + " · ") {
            session.summary = note.isEmpty ? previousTitle : "\(previousTitle) · \(session.summary)"
        }
        session.actionItemId = target.id
        session.goalId = target.goal?.id
        session.title = target.title
        session.categoryName = target.categoryName
        session.colorToken = target.colorToken
    }

    private static func preferredAction(in actions: [ActionItem], weekKey: String, kind: TrackingKind,
                                        title: String, fallbackTitle: String? = nil, allowFallback: Bool = true) -> ActionItem? {
        let eligible = actions.filter { !$0.isArchived && $0.weekKey == weekKey && $0.trackingKind == kind }
            .sorted {
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                return $0.createdAt < $1.createdAt
            }
        if let exact = eligible.first(where: { $0.title == title }) { return exact }
        guard allowFallback else { return nil }
        if let fallbackTitle, let fallback = eligible.first(where: { $0.title == fallbackTitle }) { return fallback }
        return eligible.first
    }
}
