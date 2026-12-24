import XCTest
@testable import StudyLedger

final class ICSExporterTests: XCTestCase {
    func testTimedEventUsesUTCWithEscapedTextAndStableIdentifier() {
        let id = UUID()
        let start = Date(timeIntervalSince1970: 0)
        let entry = ICSExporter.Event(id: id, title: "阅读,错题;A\\B", notes: "第一行\r\n第二行",
                                      start: start, end: start.addingTimeInterval(3600))
        let result = ICSExporter.render([entry], timestamp: start)
        XCTAssertTrue(result.hasPrefix("BEGIN:VCALENDAR\r\n"))
        XCTAssertTrue(result.contains("UID:\(id.uuidString)@studyledger\r\n"))
        XCTAssertTrue(result.contains("DTSTAMP:19700101T000000Z\r\n"))
        XCTAssertTrue(result.contains("DTSTART:19700101T000000Z\r\nDTEND:19700101T010000Z\r\n"))
        XCTAssertTrue(result.contains("SUMMARY:阅读\\,错题\\;A\\\\B\r\n"))
        XCTAssertTrue(result.contains("DESCRIPTION:第一行\\n第二行\r\n"))
        XCTAssertTrue(result.hasSuffix("END:VCALENDAR\r\n"))
    }

    func testAllDayUsesLocalDateAndExclusiveEnd() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let start = Date(timeIntervalSince1970: -8 * 3600)
        let result = ICSExporter.render([.init(id: UUID(), title: "全天", notes: "", start: start,
                                               end: start.addingTimeInterval(86_400), allDay: true)],
                                        timestamp: start, timeZone: zone)
        XCTAssertTrue(result.contains("DTSTART;VALUE=DATE:19700101\r\n"))
        XCTAssertTrue(result.contains("DTEND;VALUE=DATE:19700102\r\n"))
    }

    func testUTF8FoldingPreservesEveryCharacter() {
        let title = String(repeating: "中文📚", count: 50)
        let start = Date(timeIntervalSince1970: 0)
        let result = ICSExporter.render([.init(id: UUID(), title: title, notes: "", start: start, end: start)],
                                        timestamp: start)
        XCTAssertTrue(result.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        XCTAssertTrue(result.replacingOccurrences(of: "\r\n ", with: "").contains("SUMMARY:\(title)\r\n"))
    }
}
