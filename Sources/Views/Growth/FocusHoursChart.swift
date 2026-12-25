import Charts
import SwiftUI

struct FocusHoursChart: View {
    let hours: FocusHours

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("高效专注时段").font(.title3.weight(.semibold))
            Text(hours.conclusion).font(.subheadline).foregroundStyle(RoseInkTheme.textSecondary)
            if let peak = hours.peak {
                Chart(0..<24, id: \.self) { hour in
                    RectangleMark(xStart: .value("开始", Double(hour) + 0.12),
                                  xEnd: .value("结束", Double(hour) + 0.88),
                                  yStart: .value("专注秒数", 0),
                                  yEnd: .value("专注秒数", hours.seconds[hour]))
                        .foregroundStyle(peak.contains(hour) ? RoseInkTheme.accent : RoseInkTheme.barMuted)
                        .cornerRadius(3)
                        .accessibilityLabel("\(hour) 时")
                        .accessibilityValue(LedgerFormat.shortDuration(hours.seconds[hour]))
                }
                .chartXScale(domain: 0.0...24.0, range: .plotDimension(startPadding: 10, endPadding: 14))
                .chartXAxis {
                    AxisMarks(values: [0.0, 6.0, 12.0, 18.0, 24.0]) { value in
                        if let hour = value.as(Double.self) {
                            AxisValueLabel(anchor: hour == 24 ? .topTrailing : .top) {
                                Text("\(Int(hour))时").font(.caption2)
                            }
                        }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 132)
                .padding(.top, 6)
            }
        }
        .foregroundStyle(RoseInkTheme.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(RoseInkTheme.surfaceRaised, in: RoundedRectangle(cornerRadius: 20))
    }
}
