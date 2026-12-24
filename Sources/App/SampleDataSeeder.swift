import Foundation
import SwiftData

@MainActor
enum SampleDataSeeder {
    static let migrationKey = "studyledger.bundledHistoryV1Applied"

    static func seedIfNeeded(in context: ModelContext, now: Date = .now, defaults: UserDefaults = .standard,
                             bundle: Bundle = .main, weeks: WeekCalculator = .init()) throws {
        guard !defaults.bool(forKey: migrationKey) else { return }
        guard let url = bundle.url(forResource: "InitialHistory", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let history = try ChengzhangImporter.decode(Data(contentsOf: url))
        _ = try ChengzhangImporter.apply(history, in: context, weeks: weeks)
        try TemplateStore.materialize(weekKey: weeks.key(for: now), in: context)
        defaults.set(true, forKey: migrationKey)
    }
    static let relinkMigrationKey = "studyledger.relinkUnlinkedSessionsV1Applied"

    static func relinkUnlinkedSessionsIfNeeded(in context: ModelContext, defaults: UserDefaults = .standard,
                                              weeks: WeekCalculator = .init()) throws {
        guard !defaults.bool(forKey: relinkMigrationKey) else { return }

        let actions = try context.fetch(FetchDescriptor<ActionItem>())
        let knownIDs = Set(actions.map(\.id))
        let candidates = actions.filter { !$0.isSample }
        let sessions = try context.fetch(FetchDescriptor<StudySession>(predicate: #Predicate {
            !$0.isSample && $0.durationSeconds > 0
        }))
        for session in sessions {
            if let id = session.actionItemId, knownIDs.contains(id) { continue }
            guard let target = DefaultTaskLinker.replacement(for: session, in: candidates, weeks: weeks) else { continue }
            DefaultTaskLinker.link(session, to: target)
        }

        if context.hasChanges { try LedgerStore.save(context) }
        defaults.set(true, forKey: relinkMigrationKey)
    }

}
