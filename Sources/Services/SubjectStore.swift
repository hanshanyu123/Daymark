import Foundation
import Observation

enum SubjectStoreError: LocalizedError, Equatable {
    case empty
    case duplicate(String)
    case notFound

    var errorDescription: String? {
        switch self {
        case .empty: return "名称不能为空。"
        case .duplicate(let name): return "已有「\(name)」，不能重复添加"
        case .notFound: return "未找到该项目。"
        }
    }
}

struct SubjectItem: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var ownerKey: String = SubjectStore.defaultOwnerKey
    var sortOrder: Int = 0

    init(id: UUID = UUID(), name: String, ownerKey: String = SubjectStore.defaultOwnerKey, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.ownerKey = SubjectStore.ownerKey(for: ownerKey)
        self.sortOrder = sortOrder
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, ownerKey, sortOrder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        let decodedOwner = try container.decodeIfPresent(String.self, forKey: .ownerKey)
        ownerKey = SubjectStore.ownerKey(for: decodedOwner)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}

@MainActor @Observable
final class SubjectStore {
    nonisolated static let storageKey = "studyledger.subjects.v1"
    nonisolated static let defaultOwnerKey = "学习"

    private let defaults: UserDefaults
    private(set) var subjects: [SubjectItem] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    nonisolated static func ownerKey(for actionTitle: String?) -> String {
        let cleaned = actionTitle?.ledgerTrimmed ?? ""
        return cleaned.isEmpty ? defaultOwnerKey : cleaned
    }

    func subjects(for ownerKey: String) -> [SubjectItem] {
        let normalized = Self.ownerKey(for: ownerKey)
        return subjects
            .filter { $0.ownerKey.compare(normalized, options: .caseInsensitive) == .orderedSame }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    @discardableResult
    func add(name: String, for ownerKey: String = SubjectStore.defaultOwnerKey) -> Result<SubjectItem, SubjectStoreError> {
        let cleaned = name.ledgerTrimmed
        guard !cleaned.isEmpty else { return .failure(.empty) }
        let owner = Self.ownerKey(for: ownerKey)
        if subjects(for: owner).contains(where: { $0.name.compare(cleaned, options: .caseInsensitive) == .orderedSame }) {
            return .failure(.duplicate(cleaned))
        }
        let nextOrder = (subjects(for: owner).map(\.sortOrder).max() ?? -1) + 1
        let item = SubjectItem(name: cleaned, ownerKey: owner, sortOrder: nextOrder)
        subjects.append(item)
        save()
        return .success(item)
    }

    @discardableResult
    func rename(id: UUID, to newName: String) -> Result<Void, SubjectStoreError> {
        let cleaned = newName.ledgerTrimmed
        guard !cleaned.isEmpty else { return .failure(.empty) }
        guard let index = subjects.firstIndex(where: { $0.id == id }) else { return .failure(.notFound) }
        let owner = subjects[index].ownerKey
        if subjects.contains(where: {
            $0.id != id &&
            $0.ownerKey.compare(owner, options: .caseInsensitive) == .orderedSame &&
            $0.name.compare(cleaned, options: .caseInsensitive) == .orderedSame
        }) {
            return .failure(.duplicate(cleaned))
        }
        subjects[index].name = cleaned
        save()
        return .success(())
    }

    func delete(id: UUID) {
        guard let removed = subjects.first(where: { $0.id == id }) else { return }
        subjects.removeAll { $0.id == id }
        normalizeSortOrder(for: removed.ownerKey)
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int, for ownerKey: String = SubjectStore.defaultOwnerKey) {
        let owner = Self.ownerKey(for: ownerKey)
        var group = subjects(for: owner)
        let moving = source.sorted().map { group[$0] }
        for index in source.sorted(by: >) { group.remove(at: index) }
        let removedBefore = source.filter { $0 < destination }.count
        let target = max(0, min(group.count, destination - removedBefore))
        group.insert(contentsOf: moving, at: target)
        for index in group.indices {
            group[index].sortOrder = index
        }
        subjects.removeAll { $0.ownerKey.compare(owner, options: .caseInsensitive) == .orderedSame }
        subjects.append(contentsOf: group)
        save()
    }

    func migrateOwner(from oldKey: String, to newKey: String) {
        let sourceOwner = Self.ownerKey(for: oldKey)
        let targetOwner = Self.ownerKey(for: newKey)
        guard sourceOwner.compare(targetOwner, options: .caseInsensitive) != .orderedSame else { return }
        let existingTargetNames = Set(subjects(for: targetOwner).map { $0.name.lowercased() })
        var nextOrder = (subjects(for: targetOwner).map(\.sortOrder).max() ?? -1) + 1
        var changed = false
        for index in subjects.indices {
            guard subjects[index].ownerKey.compare(sourceOwner, options: .caseInsensitive) == .orderedSame else { continue }
            if existingTargetNames.contains(subjects[index].name.lowercased()) { continue }
            subjects[index].ownerKey = targetOwner
            subjects[index].sortOrder = nextOrder
            nextOrder += 1
            changed = true
        }
        if changed {
            normalizeSortOrder(for: targetOwner)
            save()
        }
    }

    private func normalizeSortOrder(for ownerKey: String) {
        let owner = Self.ownerKey(for: ownerKey)
        let ordered = subjects(for: owner)
        for (order, item) in ordered.enumerated() {
            if let idx = subjects.firstIndex(where: { $0.id == item.id }) {
                subjects[idx].sortOrder = order
            }
        }
    }

    func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([SubjectItem].self, from: data) else {
            subjects = []
            return
        }
        subjects = decoded.sorted {
            if $0.ownerKey != $1.ownerKey { return $0.ownerKey < $1.ownerKey }
            return $0.sortOrder < $1.sortOrder
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(subjects) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
