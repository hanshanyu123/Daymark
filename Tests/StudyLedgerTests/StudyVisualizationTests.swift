import SwiftUI
import XCTest
@testable import StudyLedger

final class StudyVisualizationTests: XCTestCase {
    private let weeks = WeekCalculator(timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)

    func testDailyBarsHaveFiniteWidthInsideEachSelectableSlot() {
        for count in [7, 28] {
            let bins = StudyDayBins(count: count)
            XCTAssertEqual(bins.labels, count == 7 ? [0, 1, 2, 3, 4, 5, 6] : [0, 7, 14, 21])
            for index in 0..<count {
                let bar = bins.bar(at: index)
                XCTAssertGreaterThan(bar.upperBound - bar.lowerBound, 0.5)
                XCTAssertTrue(bins.domain.contains(bar.lowerBound))
                XCTAssertTrue(bins.domain.contains(bar.upperBound))
                XCTAssertEqual(bins.index(at: bar.lowerBound), index)
                XCTAssertEqual(bins.index(at: bar.upperBound), index)
            }
            XCTAssertEqual(bins.index(at: -0.5), 0)
            XCTAssertEqual(bins.index(at: Double(count) - 0.5), count - 1)
        }
        XCTAssertNil(StudyDayBins(count: 0).index(at: 0))
    }

    func testEmptyDayKeepsItsSlotWhenRangeChanges() throws {
        let today = try XCTUnwrap(weeks.start(of: "2026-W51"))
        let facts = [fact(today, 196 * 60), fact(weeks.day(today, shiftedBy: -2), 3600)]
        for count in [7, 28] {
            let days = LedgerStatistics.daily(facts, through: today, count: count, weeks: weeks)
            let index = try XCTUnwrap(StudyDayBins(count: count).index(at: Double(count - 2) + 0.35))
            XCTAssertEqual(days[index].date, weeks.day(today, shiftedBy: -1))
            XCTAssertEqual(days[index].seconds, 0)
            XCTAssertEqual(days.last?.seconds, 196 * 60)
            XCTAssertEqual(days.map(\.seconds).reduce(0, +), (196 + 60) * 60)
        }
    }

    func testHeatmapEndsOnSundayAndPreservesDailyReadoutsAcrossNewYear() throws {
        let monday = try XCTUnwrap(weeks.start(of: "2026-W01"))
        let today = weeks.day(monday, shiftedBy: 3)
        let facts = [fact(monday, 0), fact(today, 3600), fact(today.addingTimeInterval(7200), 5760)]
        let days = StudyHeatmap.gridDays(facts, today: today, weeks: weeks)
        XCTAssertEqual(days.count, 52 * 7)
        XCTAssertEqual(days.suffix(7).first?.date, monday)
        XCTAssertEqual(days.last?.date, weeks.day(monday, shiftedBy: 6))
        XCTAssertEqual(days.suffix(7).map(\.records), [1, 0, 0, 2, 0, 0, 0])
        XCTAssertEqual(days.suffix(7).map { StudyHeatmapScale.level(seconds: $0.seconds, records: $0.records) },
                       [1, 0, 0, 2, 0, 0, 0])
    }

    @MainActor
    func testChartsRenderSeparatePinkBarsInBothRanges() throws {
        let today = try XCTUnwrap(weeks.start(of: "2026-W51"))
        for count in [7, 28] {
            let days = (0..<count).map { index in
                LedgerStatistics.Day(date: weeks.day(today, shiftedBy: index - count + 1),
                                     seconds: index == 2 ? 0 : 7200, records: index == 2 ? 0 : 1)
            }
            let chart = DailyStudyChart(days: days, weeks: weeks).frame(width: 360).background(.white)
            let image = try XCTUnwrap(ImageRenderer(content: chart).cgImage)
            // Count contiguous runs of pink pixels on a scan line through the bars.
            let width = image.width
            var pixels = [UInt8](repeating: 0, count: width * 4)
            try pixels.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: 1,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: -image.height / 3, width: width, height: image.height))
            }
            var bars = 0
            var previousPink = false
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let pink = pixels[i] > 225 && pixels[i + 1] < 205 && pixels[i + 2] > pixels[i + 1]
                if pink && !previousPink { bars += 1 }
                previousPink = pink
            }
            XCTAssertEqual(bars, count - 1, "Expected one visible bar per nonzero day")
        }
    }

    private func fact(_ date: Date, _ seconds: Int) -> SessionFact {
        SessionFact(startedAt: date, weekKey: weeks.key(for: date), durationSeconds: seconds,
                    countDelta: seconds == 0 ? 1 : 0, categoryName: "", colorToken: "", actionItemId: nil)
    }
}
