import Foundation

enum ColorToken: String, CaseIterable, Identifiable {
    case blue, green, orange, indigo, teal, red, pink
    var id: Self { self }
    var label: String {
        switch self {
        case .blue: return "蓝"
        case .green: return "绿"
        case .orange: return "橙"
        case .indigo: return "靛蓝"
        case .teal: return "青"
        case .red: return "红"
        case .pink: return "粉"
        }
    }
}

enum ActionScope: String, CaseIterable, Identifiable {
    case today, week
    var id: Self { self }
    var label: String { self == .today ? "今天" : "本周" }
}

enum TrackingKind: String, CaseIterable, Identifiable {
    case duration, count, check
    var id: Self { self }
    var label: String {
        switch self {
        case .duration: return "计时"
        case .count: return "计次"
        case .check: return "勾选"
        }
    }
    var unit: String { self == .duration ? "分钟" : "次" }
}

enum SessionSource: String { case timer, manual, quickCheckIn, workout }
enum CalendarSyncStatus: String { case none, synced, pending, failed }
enum CalendarDestination: String, CaseIterable {
    case plan, records
    var title: String { self == .plan ? "计划日程" : "学习记录" }
    var calendarName: String { self == .plan ? "Daymark · 计划" : "Daymark · 记录" }
}

enum LedgerCategory: String, CaseIterable, Identifiable {
    case learning = "学习与课程"
    case language = "语言与考试"
    case fitness = "健身与运动"
    case reflection = "思考与复盘"
    case other = "其他"

    var id: String { rawValue }
    var color: ColorToken {
        switch self {
        case .learning: return .blue
        case .language: return .teal
        case .fitness: return .green
        case .reflection: return .orange
        case .other: return .indigo
        }
    }

    static func color(for category: String) -> ColorToken {
        LedgerCategory(rawValue: category)?.color ?? .blue
    }
}

extension String {
    var ledgerTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
