import Foundation
import SwiftData

enum ChengzhangImporter {
    struct Export: Decodable, Sendable {
        let weekTemplate: WeekTemplate?
        let weeks: [Week]
    }

    struct WeekTemplate: Decodable, Sendable { let tasks: [Task] }

    struct Week: Decodable, Sendable {
        let date: String
        let summary: ReviewSummary?
        let reviewed: Bool?
        let tasks: [Task]
    }

    struct ReviewSummary: Decodable, Sendable {
        let highlights: String
        let blockers: String
        let nextWeekFocus: String

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                highlights = text
                blockers = ""
                nextWeekFocus = ""
            } else {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                highlights = try values.decodeIfPresent(String.self, forKey: .highlights) ?? ""
                blockers = try values.decodeIfPresent(String.self, forKey: .blockers) ?? ""
                nextWeekFocus = try values.decodeIfPresent(String.self, forKey: .nextWeekFocus) ?? ""
            }
        }

        private enum CodingKeys: String, CodingKey { case highlights, blockers, nextWeekFocus }
    }

    enum Kind: String, Decodable, Sendable { case hours, minutes, count }

    struct Task: Decodable, Sendable {
        let title: String
        let category: String?
        let kind: Kind
        let target: Double
        let period: String?
        let perDay: Double?
        let entries: [Entry]?
        let timer: TimerPreference?

        struct TimerPreference: Decodable, Sendable {
            let enabled: Bool?
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                enabled = try? value.decode(Bool.self)
            }
        }

        var tracking: TrackingKind { kind == .count ? .count : .duration }
        var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
        var categoryName: String { category ?? LedgerCategory.other.rawValue }
        var key: TaskKey { TaskKey(title: cleanTitle, category: categoryName, kind: tracking) }

        func targets() throws -> (weekly: Int, daily: Int?) {
            let scale: Double = kind == .hours ? 60 : 1
            let daily = kind != .count && (period == "day" || (perDay ?? 0) > 0)
                ? try positiveInteger((perDay ?? target / 7) * scale) : nil
            let weekly = daily.map { $0 * 7 }
            if let weekly, weekly > 1_000_000 { throw ImportError.invalidNumber }
            return (try weekly ?? positiveInteger(target * scale), daily)
        }
    }

    struct TaskKey: Hashable {
        let title: String
        let category: String
        let kind: TrackingKind
    }

    struct Entry: Decodable, Sendable {
        let id: String
        let amount: Double
        let text: String?
        let createdAt: String
        let source: String?

        private enum CodingKeys: String, CodingKey { case id, amount, text, createdAt, source }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            amount = try values.decode(Double.self, forKey: .amount)
            if amount <= 0 {
                id = ""
                text = nil
                createdAt = ""
                source = nil
                return
            }
            if let string = try? values.decode(String.self, forKey: .id) {
                id = string
            } else {
                id = String(try values.decode(Int64.self, forKey: .id))
            }
            text = try values.decodeIfPresent(String.self, forKey: .text)
            createdAt = try values.decode(String.self, forKey: .createdAt)
            source = try values.decodeIfPresent(String.self, forKey: .source)
        }
    }

    struct Result: Equatable {
        var weeks = 0
        var records = 0
        var templates = 0
    }

    enum ImportError: LocalizedError {
        case invalidDate(String), invalidNumber, missingTitle, missingEntryID, emptyExport
        var errorDescription: String? {
            switch self {
            case .invalidDate(let value): return "无法识别日期：\(value)"
            case .invalidNumber: return "有目标或记录的数值超出了支持范围。"
            case .missingTitle: return "导出数据中有任务缺少名称。"
            case .missingEntryID: return "导出数据中有记录缺少 ID。"
            case .emptyExport: return "文件里没有可导入的周模板或周记录。"
            }
        }
    }

    static func decode(_ data: Data) throws -> Export {
        let payload = try JSONDecoder().decode(Export.self, from: data)
        guard !payload.weeks.isEmpty || !(payload.weekTemplate?.tasks.isEmpty ?? true) else {
            throw ImportError.emptyExport
        }
        return payload
    }

    @MainActor
    static func preview(_ payload: Export, in container: ModelContainer,
                        weeks: WeekCalculator = .init()) throws -> Result {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        defer { context.rollback() }
        return try process(payload, in: context, weeks: weeks, commit: false)
    }

    @MainActor
    static func apply(_ payload: Export, in context: ModelContext,
                      weeks: WeekCalculator = .init()) throws -> Result {
        try process(payload, in: context, weeks: weeks, commit: true)
    }

    @MainActor
    private static func process(_ payload: Export, in context: ModelContext,
                                weeks: WeekCalculator, commit: Bool) throws -> Result {
        do {
            var templates = try context.fetch(FetchDescriptor<WeeklyTemplate>()).filter { !$0.isSample }
            var actions = try context.fetch(FetchDescriptor<ActionItem>()).filter { !$0.isSample }
            var reviews = try context.fetch(FetchDescriptor<WeeklyReview>())
            let records = try context.fetch(FetchDescriptor<StudySession>())
            var entryIDs = Set(records.filter { !$0.isSample }.compactMap(\.importedEntryId))
            var importedWeeks = Set<String>()
            var result = Result()

            let dateOnly = DateFormatter()
            dateOnly.locale = Locale(identifier: "en_US_POSIX")
            dateOnly.calendar = weeks.calendar
            dateOnly.timeZone = weeks.calendar.timeZone
            dateOnly.dateFormat = "yyyy-MM-dd"
            let standard = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

            for (index, task) in (payload.weekTemplate?.tasks ?? []).enumerated() {
                guard !task.cleanTitle.isEmpty else { throw ImportError.missingTitle }
                let targets = try task.targets()
                guard !templates.contains(where: { $0.importKey == task.key }) else { continue }
                let template = WeeklyTemplate(title: task.cleanTitle, categoryName: task.categoryName,
                                              kind: task.tracking, target: targets.weekly,
                                              dailyTargetMinutes: targets.daily, sortOrder: index)
                template.importedTimerEnabled = task.timer?.enabled
                context.insert(template)
                templates.append(template)
                result.templates += 1
            }
            for week in payload.weeks {
                guard let date = dateOnly.date(from: week.date), dateOnly.string(from: date) == week.date else {
                    throw ImportError.invalidDate(week.date)
                }
                let key = weeks.key(for: date)
                var changed = false
                if let summary = week.summary {
                    if !reviews.contains(where: { $0.weekKey == key }) {
                        let review = WeeklyReview(weekKey: key)
                        review.highlights = summary.highlights
                        review.blockers = summary.blockers
                        review.nextWeekFocus = summary.nextWeekFocus
                        review.completedAt = week.reviewed == true ? weeks.interval(for: date).end : nil
                        context.insert(review)
                        reviews.append(review)
                        changed = true
                    }
                } else if week.reviewed == true, !reviews.contains(where: { $0.weekKey == key }) {
                    let review = WeeklyReview(weekKey: key)
                    review.completedAt = weeks.interval(for: date).end
                    context.insert(review)
                    reviews.append(review)
                    changed = true
                }

                for (index, task) in week.tasks.enumerated() {
                    guard !task.cleanTitle.isEmpty else { throw ImportError.missingTitle }
                    let targets = try task.targets()
                    let template = templates.first { $0.importKey == task.key }
                    let action: ActionItem
                    if let existing = actions.first(where: { item in
                        guard item.weekKey == key && item.scope == .week else { return false }
                        return (template != nil && item.weeklyTemplateId == template?.id) || item.importKey == task.key
                    }) {
                        action = existing
                        if existing.weeklyTemplateId == nil, let template {
                            existing.weeklyTemplateId = template.id
                            changed = true
                        }
                    } else {
                        action = ActionItem(title: task.cleanTitle, categoryName: task.categoryName,
                                            colorToken: LedgerCategory.color(for: task.categoryName),
                                            scope: .week, weekKey: key, trackingKind: task.tracking,
                                            targetValue: targets.weekly, sortOrder: index)
                        action.dailyTargetMinutes = targets.daily
                        action.weeklyTemplateId = template?.id
                        context.insert(action)
                        actions.append(action)
                        changed = true
                    }
                    for entry in task.entries ?? [] where entry.amount > 0 {
                        guard !entry.id.isEmpty else { throw ImportError.missingEntryID }
                        guard entryIDs.insert(entry.id).inserted else { continue }
                        guard let end = fractional.date(from: entry.createdAt) ?? standard.date(from: entry.createdAt) else {
                            throw ImportError.invalidDate(entry.createdAt)
                        }
                        let multiplier: Double = task.kind == .hours ? 3600 : task.kind == .minutes ? 60 : 1
                        let amount = try positiveInteger(entry.amount * multiplier, limit: 100_000_000)
                        let duration = task.kind == .count ? 0 : amount
                        let start = end.addingTimeInterval(-Double(duration))
                        let record = StudySession(title: action.title, summary: entry.text ?? "",
                                                  categoryName: action.categoryName, colorToken: action.colorToken,
                                                  startedAt: start, endedAt: end, durationSeconds: duration,
                                                  countDelta: task.kind == .count ? amount : 0,
                                                  source: entry.source == "timer" ? .timer : .manual,
                                                  actionItemId: action.id, goalId: action.goal?.id)
                        // The export explicitly assigns each entry to a weekly task.
                        record.weekKey = key
                        record.createdAt = end
                        record.importedEntryId = entry.id
                        context.insert(record)
                        result.records += 1
                        changed = true
                    }
                }
                if changed { importedWeeks.insert(key) }
            }
            // Resolve surviving records against the imported tasks before removing the sample ones.
            try TemplateStore.deleteSamples(in: context, weeks: weeks)
            if commit { try LedgerStore.save(context) }
            result.weeks = importedWeeks.count
            return result
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func positiveInteger(_ amount: Double, limit: Int = 1_000_000) throws -> Int {
        guard amount.isFinite, amount.rounded() >= 1, amount.rounded() <= Double(limit) else {
            throw ImportError.invalidNumber
        }
        return Int(amount.rounded())
    }
}

private extension WeeklyTemplate {
    var importKey: ChengzhangImporter.TaskKey {
        .init(title: title, category: categoryName, kind: trackingKind)
    }
}

private extension ActionItem {
    var importKey: ChengzhangImporter.TaskKey {
        .init(title: title, category: categoryName, kind: trackingKind)
    }
}
