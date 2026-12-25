import SwiftUI
import UIKit

extension ColorToken {
    var color: Color {
        switch self {
        case .blue: return Color(uiColor: .systemBlue)
        case .green: return Color(uiColor: .systemGreen)
        case .orange: return Color(uiColor: .systemOrange)
        case .indigo: return Color(uiColor: .systemIndigo)
        case .teal: return Color(uiColor: .systemTeal)
        case .red: return Color(uiColor: .systemRed)
        case .pink: return Color(uiColor: .systemPink)
        }
    }
}

enum LedgerFormat {
    struct DurationPart: Equatable {
        let value: Int
        let unit: String
    }

    enum DurationStyle {
        case full, short, compact
    }

    static func durationParts(_ seconds: Int, style: DurationStyle = .full) -> [DurationPart] {
        if seconds <= 0 { return [DurationPart(value: 0, unit: "分钟")] }
        if seconds < 60 { return [DurationPart(value: seconds, unit: "秒")] }

        let hours = seconds / 3600
        let minutes = (seconds / 60) % 60
        if hours == 0 { return [DurationPart(value: minutes, unit: style == .compact ? "分" : "分钟")] }
        let hourPart = DurationPart(value: hours, unit: style == .compact ? "时" : "小时")
        if minutes == 0 { return [hourPart] }
        return [hourPart, DurationPart(value: minutes, unit: style == .full ? "分钟" : "分")]
    }

    static func workoutDuration(from start: Date, to end: Date) -> String {
        hoursOrMinutes(max(60, Int(end.timeIntervalSince(start))))
    }

    static func duration(_ seconds: Int) -> String { hoursOrMinutes(seconds) }

    static func hoursOrMinutes(_ seconds: Int) -> String { formattedDuration(seconds, style: .full) }

    static func shortDuration(_ seconds: Int) -> String { formattedDuration(seconds, style: .short) }

    private static func formattedDuration(_ seconds: Int, style: DurationStyle) -> String {
        durationParts(seconds, style: style).map { "\($0.value) \($0.unit)" }.joined(separator: " ")
    }

    static func focusClock(_ seconds: Int, hideSeconds: Bool) -> String {
        guard hideSeconds else { return clock(seconds) }
        return shortDuration(max(0, seconds) / 60 * 60)
    }

    static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "zh_CN"))
            .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func range(_ start: Date, _ end: Date) -> String {
        if Calendar.current.isDate(start, inSameDayAs: end) { return "\(time(start))–\(time(end))" }
        let format = Date.FormatStyle(locale: Locale(identifier: "zh_CN")).month().day()
        return "\(start.formatted(format)) \(time(start))–\(end.formatted(format)) \(time(end))"
    }

    static func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: Locale(identifier: "zh_CN")).month().day().weekday())
    }
}

struct ColorPickerRow: View {
    @Binding var selection: ColorToken

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("颜色")
                .font(.subheadline)
                .foregroundStyle(RoseInkTheme.textPrimary)
            HStack(spacing: 10) {
                ForEach(ColorToken.allCases) { token in
                    let isSelected = selection == token
                    Button {
                        selection = token
                    } label: {
                        Circle()
                            .fill(token.color)
                            .frame(width: 28, height: 28)
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .overlay {
                                if isSelected {
                                    Circle()
                                        .strokeBorder(token.color.opacity(0.35), lineWidth: 3)
                                        .padding(-4)
                                }
                            }
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(token.label)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

struct SyncGlyph: View {
    var raw: String

    var body: some View {
        switch CalendarSyncStatus(rawValue: raw) ?? .none {
        case .none: Image(systemName: "calendar").accessibilityLabel("未同步")
        case .synced: Image(systemName: "checkmark.circle").accessibilityLabel("已同步到日历")
        case .pending: Image(systemName: "clock").accessibilityLabel("等待日历同步")
        case .failed: Image(systemName: "exclamationmark.circle").accessibilityLabel("日历同步失败")
        }
    }
}

struct WeekSwitcher: View {
    @Binding var offset: Int
    var today = Date.now
    var weeks = WeekCalculator()

    var body: some View {
        HStack {
            Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("上一周")
            Spacer()
            VStack(spacing: 4) {
                Text(weeks.label(for: weeks.week(today, shiftedBy: offset))).font(.subheadline.weight(.semibold))
                if offset != 0 { Button("回到本周") { offset = 0 }.font(.footnote) }
            }
            .multilineTextAlignment(.center)
            .monospacedDigit()
            Spacer()
            Button { offset += 1 } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("下一周")
        }
        .buttonStyle(.borderless)
    }
}

extension View {
    func ledgerError(_ message: Binding<String?>) -> some View {
        alert("操作未完成", isPresented: Binding(get: { message.wrappedValue != nil },
                                                 set: { if !$0 { message.wrappedValue = nil } })) {
            Button("好", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

extension LedgerFormat {
    static func taskActivity(_ item: ActionItem, value: Int) -> String {
        item.trackingKind == .count ? "\(value) 次" : hoursOrMinutes(value)
    }

    static func progress(_ progress: ActionProgress, kind: TrackingKind) -> String {
        switch kind {
        case .duration:
            return "\(shortDuration(progress.value)) / \(shortDuration(progress.target))"
        case .count:
            return "\(progress.value) / \(progress.target) 次"
        case .check:
            return progress.complete ? "已完成" : "待完成"
        }
    }
}

struct TaskProgressRow: View {
    let item: ActionItem
    let progress: ActionProgress
    let period: String

    var body: some View {
        let color = (ColorToken(rawValue: item.colorToken) ?? .blue).color
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.trackingKind == .duration ? "clock" : item.trackingKind == .count ? "number" : "checkmark")
                .font(.system(.subheadline, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(color.opacity(0.12), in: Circle())
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.headline).foregroundStyle(.primary)
                if !item.categoryName.isEmpty {
                    Text(item.categoryName).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(period) \(LedgerFormat.progress(progress, kind: item.trackingKind))")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                ProgressView(value: progress.complete ? 1 : progress.fraction)
                    .tint(color).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
