import Charts
import SwiftUI

// One unit per local calendar day, including days without sessions.
struct StudyDayBins {
    let count: Int

    var domain: ClosedRange<Double> { -0.5...(Double(count) - 0.5) }
    var labels: [Double] { stride(from: 0, to: count, by: count == 7 ? 1 : 7).map(Double.init) }

    func bar(at index: Int) -> ClosedRange<Double> {
        let halfWidth = count == 7 ? 0.265 : 0.32
        return (Double(index) - halfWidth)...(Double(index) + halfWidth)
    }

    func index(at position: Double) -> Int? {
        guard count > 0, position.isFinite else { return nil }
        return Int(min(Double(count - 1), max(0, position.rounded())))
    }
}

struct DailyStudyChart: View {
    let days: [LedgerStatistics.Day]
    let weeks: WeekCalculator
    @State private var rawSelection: Double?
    @State private var selectedDate: Date?

    var body: some View {
        if let latest = days.last {
            let selected = days.first { $0.date == selectedDate } ?? latest
            let bins = StudyDayBins(count: days.count)
            let scale = ChartScaleCalculator(maxHours: Self.hours(days.map(\.seconds).max() ?? 0))
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(fullDate(selected.date))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(RoseInkTheme.textSecondary)
                    Spacer(minLength: 0)
                    Text(LedgerFormat.shortDuration(selected.seconds))
                        .font(.headline)
                        .foregroundStyle(RoseInkTheme.heroNumber)
                        .multilineTextAlignment(.trailing)
                }
                .monospacedDigit()
                .accessibilityElement(children: .combine)

                Chart {
                    ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                        let bar = bins.bar(at: index)
                        RectangleMark(xStart: .value("日期", bar.lowerBound),
                                      xEnd: .value("日期", bar.upperBound),
                                      yStart: .value("小时", 0.0),
                                      yEnd: .value("小时", Self.hours(day.seconds)))
                            .cornerRadius(days.count == 7 ? 4 : 2)
                            .foregroundStyle(day.date == selected.date ? RoseInkTheme.accent : RoseInkTheme.barMuted)
                            .accessibilityLabel(fullDate(day.date))
                            .accessibilityValue(LedgerFormat.hoursOrMinutes(day.seconds))
                    }
                }
                .chartXScale(domain: bins.domain)
                .chartYScale(domain: scale.domain)
                .chartXAxis(.hidden)
                .chartBackground { proxy in
                    GeometryReader { geometry in
                        if let frame = proxy.plotFrame {
                            let plot = geometry[frame]
                            ForEach(bins.labels, id: \.self) { tick in
                                let day = days[Int(tick)]
                                if let x = proxy.position(forX: tick) {
                                    Text(shortDate(day.date))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(day.date == selected.date ? RoseInkTheme.textPrimary : RoseInkTheme.textSecondary)
                                        .fixedSize()
                                        .position(x: plot.minX + x, y: plot.maxY + 12)
                                }
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: scale.ticks) { mark in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(RoseInkTheme.separator)
                        if let tick = mark.as(Double.self) {
                            AxisValueLabel {
                                Text(scale.label(for: tick))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(RoseInkTheme.textSecondary)
                            }
                        }
                    }
                }
                .chartXSelection(value: $rawSelection)
                .chartGesture { proxy in
                    SpatialTapGesture().onEnded { value in
                        proxy.selectXValue(at: value.location.x)
                    }
                    .simultaneously(with: DragGesture(minimumDistance: 8).onChanged { value in
                        proxy.selectXValue(at: value.location.x)
                    })
                }
                .frame(height: 154)
                .padding(.bottom, 22)
                .accessibilityLabel("每日学习时长")
            }
            .padding(16)
            .roseInkCard()
            .onChange(of: rawSelection) { _, raw in
                guard let raw, let index = bins.index(at: raw) else { return }
                selectedDate = days[index].date
            }
            .onChange(of: days.count) { rawSelection = nil }
            .sensoryFeedback(.selection, trigger: selected.date)
        }
    }

    private static func hours(_ seconds: Int) -> Double { Double(seconds) / 3600 }

    private func shortDate(_ date: Date) -> String {
        if days.count == 7 { return weekday(date) }
        return "\(weeks.calendar.component(.month, from: date))/\(weeks.calendar.component(.day, from: date))"
    }

    private func fullDate(_ date: Date) -> String {
        "\(weeks.calendar.component(.month, from: date)) 月 \(weeks.calendar.component(.day, from: date)) 日 周\(weekday(date))"
    }

    private func weekday(_ date: Date) -> String {
        ["日", "一", "二", "三", "四", "五", "六"][weeks.calendar.component(.weekday, from: date) - 1]
    }
}
