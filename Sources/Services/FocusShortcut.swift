import Foundation

struct FocusShortcut {
    let subject: String?
    let note: String

    var label: String {
        [subject ?? "", note].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func latest(for item: ActionItem, actions: [ActionItem], sessions: [StudySession]) -> FocusShortcut? {
        var ids: Set<UUID> = [item.id]
        if let template = item.weeklyTemplateId {
            ids.formUnion(actions.filter { $0.weeklyTemplateId == template && $0.trackingKind == .duration }.map(\.id))
        }
        var latest: (date: Date, shortcut: FocusShortcut)?
        for session in sessions {
            guard let id = session.actionItemId, ids.contains(id), session.durationSeconds > 0 else { continue }
            if let latest, session.startedAt <= latest.date { continue }
            let shortcut = FocusShortcut(subject: subject(for: session, item: item), note: session.summary.ledgerTrimmed)
            if shortcut.subject != nil || !shortcut.note.isEmpty {
                latest = (session.startedAt, shortcut)
            }
        }
        return latest?.shortcut
    }

    private static func subject(for session: StudySession, item: ActionItem) -> String? {
        let name = session.categoryName.ledgerTrimmed
        guard !name.isEmpty, name.caseInsensitiveCompare(item.categoryName.ledgerTrimmed) != .orderedSame else { return nil }
        return name
    }
}

struct FocusStart {
    let date: Date
    let minutesAgo: Int?

    static let presets = [5, 10, 15, 30]

    static func preset(_ minutes: Int, now: Date) -> FocusStart {
        FocusStart(date: now.addingTimeInterval(-TimeInterval(minutes * 60)), minutesAgo: minutes)
    }

    static func customRange(now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        max(calendar.startOfDay(for: now), now.addingTimeInterval(-6 * 3600))...now
    }

    static func custom(_ date: Date, now: Date, calendar: Calendar = .current) -> FocusStart? {
        guard customRange(now: now, calendar: calendar).contains(date) else { return nil }
        return FocusStart(date: date, minutesAgo: nil)
    }

    var label: String {
        let time = LedgerFormat.time(date)
        guard let minutesAgo else { return "起计：\(time)" }
        return "起计：\(minutesAgo) 分钟前（\(time)）"
    }
}
