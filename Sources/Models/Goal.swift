import Foundation
import SwiftData

@Model
final class Goal {
    @Attribute(.unique) var id: UUID
    var title: String
    var notes: String
    var categoryName: String
    var colorToken: String
    var targetMinutes: Int?
    var deadline: Date?
    var isArchived = false
    var createdAt: Date
    var isSample = false
    @Relationship(deleteRule: .cascade, inverse: \GoalMilestone.goal)
    var milestones: [GoalMilestone] = []
    @Relationship(deleteRule: .nullify, inverse: \ActionItem.goal)
    var actions: [ActionItem] = []

    init(title: String, notes: String = "", categoryName: String, colorToken: ColorToken = .blue,
         targetMinutes: Int? = nil, deadline: Date? = nil) {
        id = UUID()
        self.title = title
        self.notes = notes
        self.categoryName = categoryName
        self.colorToken = colorToken.rawValue
        self.targetMinutes = targetMinutes
        self.deadline = deadline
        createdAt = .now
    }
}

@Model
final class GoalMilestone {
    @Attribute(.unique) var id: UUID
    var title: String
    var isCompleted = false
    var sortOrder: Int
    var completedAt: Date?
    var goal: Goal?

    init(title: String, sortOrder: Int) {
        id = UUID()
        self.title = title
        self.sortOrder = sortOrder
    }
}
