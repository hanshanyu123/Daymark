import Foundation

enum ICSExporter {
    struct Event {
        var id: UUID
        var title: String
        var notes: String
        var start: Date
        var end: Date
        var allDay = false
    }

    static func render(_ events: [Event], timestamp: Date = .now,
                       timeZone: TimeZone = .current) -> String {
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let local = DateFormatter()
        local.locale = utc.locale
        local.timeZone = timeZone
        local.dateFormat = "yyyyMMdd"
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//StudyLedger//Calendar Export//ZH", "CALSCALE:GREGORIAN"]
        for event in events {
            let format = event.allDay ? local : utc
            let qualifier = event.allDay ? ";VALUE=DATE" : ""
            lines += ["BEGIN:VEVENT", "UID:\(event.id.uuidString)@studyledger",
                      "DTSTAMP:\(utc.string(from: timestamp))",
                      "DTSTART\(qualifier):\(format.string(from: event.start))",
                      "DTEND\(qualifier):\(format.string(from: event.end))",
                      "SUMMARY:\(escape(event.title))", "DESCRIPTION:\(escape(event.notes))", "END:VEVENT"]
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ input: String) -> String {
        input.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
    }

    private static func fold(_ line: String) -> String {
        var result = ""
        var bytes = 0
        for scalar in line.unicodeScalars {
            let length = String(scalar).utf8.count
            if bytes + length > 75 {
                result += "\r\n "
                bytes = 1
            }
            result.unicodeScalars.append(scalar)
            bytes += length
        }
        return result
    }
}
