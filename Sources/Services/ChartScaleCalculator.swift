import Foundation

struct ChartScaleCalculator: Equatable {
    let ticks: [Double]
    private let showsMinutes: Bool

    var domain: ClosedRange<Double> { 0...(ticks.last ?? 1) }

    init(maxHours: Double) {
        let maxHours = maxHours.isFinite ? max(0, maxHours) : 0
        showsMinutes = maxHours <= 1
        switch maxHours {
        case ...1: ticks = [0, 0.25, 0.5, 0.75, 1]
        case ...4: ticks = [0, 1, 2, 3, 4]
        case ...8: ticks = [0, 2, 4, 6, 8]
        case ...12: ticks = [0, 3, 6, 9, 12]
        default:
            let step: Double = maxHours <= 20 ? 4 : 6
            let top = ceil(maxHours / step) * step
            ticks = Array(stride(from: 0, through: top, by: step))
        }
    }

    func label(for tick: Double) -> String {
        if tick == 0 { return "0" }
        if showsMinutes { return "\(Int((tick * 60).rounded()))分" }
        return "\(Int(tick))h"
    }
}

enum StudyHeatmapScale {
    static func level(seconds: Int, records: Int) -> Int {
        guard seconds > 0 || records > 0 else { return 0 }
        switch seconds {
        case ..<(90 * 60): return 1
        case ..<(210 * 60): return 2
        case ..<(330 * 60): return 3
        default: return 4
        }
    }
}
