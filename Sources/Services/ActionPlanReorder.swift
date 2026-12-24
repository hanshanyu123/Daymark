import Foundation
import SwiftData

enum TemplateWeekStatus: Equatable {
    case active(ActionItem)
    case archived(ActionItem)
    case missing
}

struct ActionDuplicateResult {
    let activeDuplicateTitle: String?
    let archivedDuplicate: ActionItem?

    var isBlocked: Bool {
        activeDuplicateTitle != nil || archivedDuplicate != nil
    }
}

@MainActor
enum ActionPlanCoordinator {
    static func templateStatus(for template: WeeklyTemplate, weekKey: String, actions: [ActionItem]) -> TemplateWeekStatus {
        let matching = actions.filter { $0.weekKey == weekKey && $0.weeklyTemplateId == template.id }
        if let active = matching.first(where: { !$0.isArchived }) {
            return .active(active)
        }
        if let archived = matching.first(where: { $0.isArchived }) {
            return .archived(archived)
        }
        return .missing
    }

    static func checkDuplicates(
        title: String,
        editingItem: ActionItem?,
        targetWeekKey: String,
        inTemplate: Bool,
        actions: [ActionItem],
        templates: [WeeklyTemplate]
    ) -> ActionDuplicateResult {
        let cleaned = title.ledgerTrimmed
        guard !cleaned.isEmpty else { return ActionDuplicateResult(activeDuplicateTitle: nil, archivedDuplicate: nil) }

        if let activeAction = actions.first(where: {
            $0.id != editingItem?.id &&
            !$0.isArchived &&
            $0.weekKey == targetWeekKey &&
            $0.title.ledgerTrimmed.compare(cleaned, options: .caseInsensitive) == .orderedSame
        }) {
            return ActionDuplicateResult(activeDuplicateTitle: activeAction.title, archivedDuplicate: nil)
        }

        if inTemplate,
           let activeTemplate = templates.first(where: {
               !$0.isSample &&
               $0.id != editingItem?.weeklyTemplateId &&
               $0.title.ledgerTrimmed.compare(cleaned, options: .caseInsensitive) == .orderedSame
           }) {
            return ActionDuplicateResult(activeDuplicateTitle: activeTemplate.title, archivedDuplicate: nil)
        }

        if editingItem == nil,
           let archived = actions.first(where: {
               $0.isArchived &&
               $0.weekKey == targetWeekKey &&
               $0.title.ledgerTrimmed.compare(cleaned, options: .caseInsensitive) == .orderedSame
           }) {
            return ActionDuplicateResult(activeDuplicateTitle: nil, archivedDuplicate: archived)
        }

        return ActionDuplicateResult(activeDuplicateTitle: nil, archivedDuplicate: nil)
    }

    static func reorderActions(
        _ displayed: [ActionItem],
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        templates: [WeeklyTemplate],
        in context: ModelContext
    ) throws {
        var reordered = displayed
        let moving = source.sorted().map { reordered[$0] }
        for index in source.sorted(by: >) { reordered.remove(at: index) }
        let removedBefore = source.filter { $0 < destination }.count
        let target = max(0, min(reordered.count, destination - removedBefore))
        reordered.insert(contentsOf: moving, at: target)

        let templateById = Dictionary(uniqueKeysWithValues: templates.map { ($0.id, $0) })
        for (index, item) in reordered.enumerated() {
            item.sortOrder = index
            if let templateId = item.weeklyTemplateId, let template = templateById[templateId] {
                template.sortOrder = index
            }
        }
        try LedgerStore.save(context)
    }

    static func reorderTemplates(
        _ displayed: [WeeklyTemplate],
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        currentWeekKey: String,
        actions: [ActionItem],
        in context: ModelContext
    ) throws {
        var reordered = displayed
        let moving = source.sorted().map { reordered[$0] }
        for index in source.sorted(by: >) { reordered.remove(at: index) }
        let removedBefore = source.filter { $0 < destination }.count
        let target = max(0, min(reordered.count, destination - removedBefore))
        reordered.insert(contentsOf: moving, at: target)

        for (index, template) in reordered.enumerated() {
            template.sortOrder = index
            for action in actions where action.weekKey == currentWeekKey && action.weeklyTemplateId == template.id {
                action.sortOrder = index
            }
        }
        try LedgerStore.save(context)
    }
}
