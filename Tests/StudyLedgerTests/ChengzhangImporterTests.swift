import SwiftData
import XCTest
@testable import StudyLedger

final class ChengzhangImporterTests: XCTestCase {
    private static let fixture = """
    {
      "weekTemplate":{"tasks":[
        {"title":"学习","category":"学习与课程","kind":"hours","period":"day","perDay":6,"target":42,"timer":true},
        {"title":"英语学习","category":"语言与考试","kind":"minutes","period":"day","perDay":60,"target":420},
        {"title":"健身","category":"健身与运动","kind":"count","target":3}
      ]},
      "weeks":[
        {
          "date":"2026-11-23","summary":"本周复习了卷积","reviewed":true,"tasks":[
            {"title":"学习","category":"学习与课程","kind":"hours","target":42,"period":"day","perDay":6,
             "entries":[
               {"id":"h1","createdAt":"2026-11-24T16:00:00+08:00","amount":4.5,"text":"数字信号处理","source":"timer"},
               {"id":17,"createdAt":"2026-11-24T19:00:00.000+08:00","amount":0.75,"text":"","source":"manual"},
               {"amount":0}
             ]},
            {"title":"英语学习","category":"语言与考试","kind":"minutes","target":420,"period":"day","perDay":60,
             "entries":[{"id":"m1","createdAt":"2026-11-24T10:00:00Z","amount":90,"source":"manual"}]},
            {"title":"健身","category":"健身与运动","kind":"count","target":3,
             "entries":[{"id":"c1","createdAt":"2026-11-24T12:00:00Z","amount":1,"text":"腿部训练"}]}
          ]
        },
        {
          "date":"2026-11-30","reviewed":false,
          "summary":{"highlights":"精读","blockers":"时间少","nextWeekFocus":"早起"},
          "tasks":[{"title":"学习","category":"学习与课程","kind":"hours","target":42,"period":"day","perDay":6,
                    "entries":[{"id":"h2","createdAt":"2026-12-02T12:00:00Z","amount":1.5,"source":"manual"}]}]
        }
      ]
    }
    """

    @MainActor private static func store() throws -> ModelContainer {
        try ModelContainer(for: WeeklyTemplate.self, ActionItem.self, StudySession.self, Goal.self,
                           GoalMilestone.self, WeeklyReview.self, PendingCalendarDeletion.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    func testImportsTemplateWeeksAndRecordsThenDeduplicates() async throws {
        try await MainActor.run {
            let container = try Self.store()
            let context = container.mainContext
            let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
            let weeks = WeekCalculator(timeZone: zone)
            let payload = try ChengzhangImporter.decode(Data(Self.fixture.utf8))
            let result = try ChengzhangImporter.apply(payload, in: context, weeks: weeks)
            XCTAssertEqual(result, .init(weeks: 2, records: 5, templates: 3))
            let templates = try context.fetch(FetchDescriptor<WeeklyTemplate>())
            let study = try XCTUnwrap(templates.first { $0.title == "学习" })
            XCTAssertEqual(study.targetValue, 2520)
            XCTAssertEqual(study.dailyTargetMinutes, 360)
            XCTAssertEqual(study.importedTimerEnabled, true)
            XCTAssertEqual(templates.first { $0.title == "英语学习" }?.dailyTargetMinutes, 60)
            XCTAssertEqual(templates.first { $0.title == "健身" }?.targetValue, 3)

            let rows = try context.fetch(FetchDescriptor<StudySession>())
            let hours = try XCTUnwrap(rows.first { $0.importedEntryId == "h1" })
            let iso = ISO8601DateFormatter()
            XCTAssertEqual(hours.startedAt, iso.date(from: "2026-11-24T03:30:00Z"))
            XCTAssertEqual(hours.endedAt, iso.date(from: "2026-11-24T08:00:00Z"))
            XCTAssertEqual(hours.durationSeconds, 16200)
            XCTAssertEqual(hours.weekKey, "2026-W48")
            XCTAssertEqual(hours.sourceRaw, "timer")
            XCTAssertEqual(hours.summary, "数字信号处理")
            XCTAssertEqual(hours.calendarExport.title, "学习 · 数字信号处理")
            let blank = try XCTUnwrap(rows.first { $0.importedEntryId == "17" })
            XCTAssertEqual(blank.durationSeconds, 2700)
            XCTAssertEqual(blank.sourceRaw, "manual")
            XCTAssertEqual(blank.calendarExport.title, "学习")
            XCTAssertEqual(rows.first { $0.importedEntryId == "m1" }?.durationSeconds, 5400)
            let count = try XCTUnwrap(rows.first { $0.importedEntryId == "c1" })
            XCTAssertEqual(count.countDelta, 1)
            XCTAssertEqual(count.durationSeconds, 0)
            XCTAssertEqual(count.startedAt, count.endedAt)
            let items = try context.fetch(FetchDescriptor<ActionItem>())
            XCTAssertEqual(items.count, 4)
            let studied = try XCTUnwrap(items.first { $0.id == hours.actionItemId })
            XCTAssertEqual(studied.weeklyTemplateId, study.id)
            XCTAssertEqual(studied.dailyTargetMinutes, 360)
            XCTAssertEqual(studied.progress(with: LedgerStore.facts(for: rows, actions: [studied])).value, 18900)
            let reviews = try context.fetch(FetchDescriptor<WeeklyReview>())
            XCTAssertNotNil(reviews.first { $0.weekKey == "2026-W48" }?.completedAt)
            XCTAssertEqual(reviews.first { $0.weekKey == "2026-W49" }?.nextWeekFocus, "早起")
            XCTAssertEqual(try ChengzhangImporter.apply(payload, in: context, weeks: weeks), .init())
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<ActionItem>()), 4)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 5)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WeeklyReview>()), 2)
        }
    }

    func testReplacementPreservesPersonalDataAndRollsBackAnInvalidImport() async throws {
        try await MainActor.run {
            let container = try Self.store()
            let context = container.mainContext
            let demo = ActionItem(title: "示例", scope: .week, weekKey: "2026-W48")
            demo.isSample = true
            demo.calendarEventIdentifier = "sample-event"
            let personal = ActionItem(title: "个人任务", scope: .week, weekKey: "2026-W48")
            context.insert(demo)
            context.insert(personal)
            try context.save()
            let broken = Self.fixture.replacingOccurrences(of: "2026-12-02T12:00:00Z", with: "not a date")
            XCTAssertThrowsError(try ChengzhangImporter.apply(ChengzhangImporter.decode(Data(broken.utf8)), in: context))
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<ActionItem>()), 2)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 0)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<PendingCalendarDeletion>()), 0)

            _ = try ChengzhangImporter.apply(ChengzhangImporter.decode(Data(Self.fixture.utf8)), in: context)
            let remaining = try context.fetch(FetchDescriptor<ActionItem>())
            XCTAssertFalse(remaining.contains { $0.isSample })
            XCTAssertTrue(remaining.contains { $0.title == "个人任务" })
            XCTAssertEqual(try context.fetch(FetchDescriptor<PendingCalendarDeletion>()).first?.identifier, "sample-event")
        }
    }

    func testRealExportShapeIgnoresTrashProfileAndEmptyEntriesAndPreviewsNetAdditions() async throws {
        try await MainActor.run {
            let avatar = "data:image/png;base64," + String(repeating: "aGVsbG8=", count: 131_072)
            let input = """
            {
              "mpProfile": {"nickName":"学习者", "avatarUrl":"\(avatar)"},
              "trash": [{"title":"已删除任务","entries":[{"id":"trash", "amount":99999}]}],
              "weekTemplate":{"tasks":[
                {"title":"学习","category":"学习与课程","kind":"hours","period":"day","perDay":6,"target":42}
              ]},
              "weeks":[{"date":"2026-11-23","reviewed":false,"tasks":[
                {"title":"学习","category":"学习与课程","kind":"hours","period":"day","perDay":6,"target":42,
                "entries":[
                  {"id":"float","amount":1.852709,"createdAt":"2026-11-24T20:00:00.139+08:00","text":"数字信号处理","source":"timer"},
                  {"amount":0}, {"id":"empty","amount":0,"createdAt":null}
                ]}
              ]}]
            }
            """
            let container = try Self.store()
            let context = container.mainContext
            let demo = ActionItem(title: "示例", scope: .week, weekKey: "2026-W48")
            demo.isSample = true
            context.insert(demo)
            try context.save()

            let payload = try ChengzhangImporter.decode(Data(input.utf8))
            let expected = ChengzhangImporter.Result(weeks: 1, records: 1, templates: 1)
            XCTAssertEqual(try ChengzhangImporter.preview(payload, in: container), expected)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<StudySession>()), 0)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WeeklyTemplate>()), 0)
            XCTAssertEqual(try context.fetch(FetchDescriptor<ActionItem>()).first?.title, "示例")
            XCTAssertEqual(try ChengzhangImporter.apply(payload, in: context), expected)

            let imported = try XCTUnwrap(context.fetch(FetchDescriptor<StudySession>()).first)
            XCTAssertEqual(imported.durationSeconds, 6670)
            XCTAssertEqual(imported.endedAt.timeIntervalSince(imported.startedAt), 6670)
            XCTAssertEqual(imported.summary, "数字信号处理")
            XCTAssertEqual(try ChengzhangImporter.preview(payload, in: container), .init())
        }
    }

    func testWeeklyMaterializationAndDailyGoalUseSameAction() async throws {
        try await MainActor.run {
            let container = try Self.store()
            let context = container.mainContext
            let weeks = WeekCalculator(timeZone: TimeZone(secondsFromGMT: 0)!)
            let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-24T08:00:00Z"))
            let key = weeks.key(for: day)
            let template = WeeklyTemplate(title: "学习", categoryName: "学习与课程", kind: .duration,
                                          target: 2520, dailyTargetMinutes: 360)
            context.insert(template)
            try context.save()
            try TemplateStore.materialize(weekKey: key, in: context)
            try TemplateStore.materialize(weekKey: key, in: context)
            let actions = try context.fetch(FetchDescriptor<ActionItem>())
            XCTAssertEqual(actions.count, 1)
            let action = try XCTUnwrap(actions.first)
            let dates = [day, day.addingTimeInterval(86400)]
            let facts = dates.map {
                SessionFact(startedAt: $0, weekKey: key, durationSeconds: 4 * 3600,
                            countDelta: 0, categoryName: "学习与课程", colorToken: "blue", actionItemId: action.id)
            }
            let daily = action.dailyProgress(on: day, with: facts)
            XCTAssertEqual(daily.value, 14400)
            XCTAssertEqual(daily.target, 21600)
            XCTAssertEqual(action.progress(with: facts).value, 28800)
            XCTAssertEqual(action.progress(with: facts).target, 151200)
        }
    }
}
