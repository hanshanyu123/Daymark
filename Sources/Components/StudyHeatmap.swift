import SwiftUI

struct StudyHeatmap: View {
    let facts: [SessionFact]
    var today = Date.now
    @State private var selectedDate: Date?
    private let weeks = WeekCalculator()
    static let columns = 52
    private let cellSize: CGFloat = 12
    private let gap: CGFloat = 3
    private let monthHeight: CGFloat = 24
    private let colors = [0xEBEDF0, 0xFFD6DF, 0xFFA3B7, 0xFF5C82, 0xE01E4F].map(RoseInkTheme.color)

    static func gridDays(_ facts: [SessionFact], today: Date, weeks: WeekCalculator) -> [LedgerStatistics.Day] {
        let sunday = weeks.day(weeks.week(today, shiftedBy: 0), shiftedBy: 6)
        return LedgerStatistics.daily(facts, through: sunday, count: 7 * columns, weeks: weeks)
    }

    var body: some View {
        let lastDay = weeks.calendar.startOfDay(for: today)
        let days = Self.gridDays(facts, today: today, weeks: weeks)
        let selected = days.first { $0.date == (selectedDate ?? lastDay) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 6) {
                weekdayLabels
                ScrollView(.horizontal, showsIndicators: false) {
                    grid(days: days, through: lastDay, selected: selected?.date)
                }
                .defaultScrollAnchor(.trailing)
            }
            let caption = selected.map(selectionDescription) ?? ""
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(caption).fixedSize()
                    Spacer(minLength: 6)
                    legend.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(caption)
                    HStack { Spacer(); legend }
                }
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
        }
        .padding(16)
        .roseInkCard()
    }

    private var weekdayLabels: some View {
        VStack(alignment: .leading, spacing: gap) {
            Color.clear.frame(width: 15, height: monthHeight - gap)
            ForEach(0..<7) { row in
                Text(["一", "", "三", "", "五", "", ""][row])
                    .font(.system(size: 10))
                    .foregroundStyle(RoseInkTheme.textSecondary)
                    .frame(width: 15, height: cellSize)
            }
        }
        .accessibilityHidden(true)
    }

    private func grid(days: [LedgerStatistics.Day], through today: Date, selected: Date?) -> some View {
        let width = CGFloat(Self.columns) * (cellSize + gap) - gap
        let months = days.indices.filter { index in
            days[index].date <= today && (index == 0 || weeks.calendar.component(.day, from: days[index].date) == 1)
        }

        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(width: width, height: monthHeight)
                .overlay(alignment: .topLeading) {
                    ForEach(months, id: \.self) { index in
                        let column = index / 7
                        let month = weeks.calendar.component(.month, from: days[index].date)
                        Text("\(month)月")
                            .font(.system(size: 11))
                            .foregroundStyle(RoseInkTheme.textSecondary)
                            .fixedSize()
                            .offset(x: min(CGFloat(column) * (cellSize + gap), width - 26), y: 2)
                    }
                }
                .accessibilityHidden(true)

            LazyHStack(spacing: gap) {
                ForEach(0..<Self.columns, id: \.self) { column in
                    VStack(spacing: gap) {
                        ForEach(days[(column * 7)..<((column + 1) * 7)]) { day in
                            if day.date > today {
                                Color.clear.frame(width: cellSize, height: cellSize)
                                    .accessibilityHidden(true)
                            } else {
                                Button { selectedDate = day.date } label: {
                                    let level = StudyHeatmapScale.level(seconds: day.seconds, records: day.records)
                                    square(level: level)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(selectionDescription(day))
                                .accessibilityAddTraits(selected == day.date ? .isSelected : [])
                            }
                        }
                    }
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 3) {
            Text("少").padding(.trailing, 3)
            ForEach(0..<5) { square(level: $0) }
            Text("多").padding(.leading, 3)
        }
        .foregroundStyle(RoseInkTheme.textSecondary)
        .accessibilityLabel("热力图强度由少到多")
    }

    private func square(level: Int) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(colors[level])
            .frame(width: cellSize, height: cellSize)
    }

    private func selectionDescription(_ day: LedgerStatistics.Day) -> String {
        let month = weeks.calendar.component(.month, from: day.date)
        let date = weeks.calendar.component(.day, from: day.date)
        let duration = LedgerFormat.shortDuration(day.seconds).replacingOccurrences(of: " ", with: "")
        let value = day.seconds > 0 ? duration : (day.records > 0 ? "已打卡" : "暂无记录")
        return "\(month)月\(date)日 · \(value)"
    }
}
