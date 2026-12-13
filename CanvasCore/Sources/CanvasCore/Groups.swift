import CoreGraphics
import Foundation

/// A named, colored region around tabs, drawings and other groups (subgroups).
///
/// Membership is explicit; the group's rectangle is derived from its members, so it follows them
/// through moves and Tidy Up.
public struct TabGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    /// `"#RRGGBB"`; `nil` draws the group in a neutral color.
    public var color: String?
    /// Tabs, drawings and nested groups, in the order they were added.
    public var members: [UUID]

    public init(id: UUID = UUID(), title: String, color: String? = nil, members: [UUID] = []) {
        self.id = id
        self.title = title
        self.color = color
        self.members = members
    }

    private enum CodingKeys: String, CodingKey { case id, title, color, members }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        members = (try? c.decodeIfPresent([UUID].self, forKey: .members)) ?? []
    }
}

/// Lookups over a document's groups. Build once per change; queries are cycle-safe.
public struct GroupIndex: Sendable {
    public let byID: [UUID: TabGroup]
    /// Member (tab, drawing or group) → the group directly containing it.
    public let parent: [UUID: UUID]
    /// Group ids, outermost first.
    public let ordered: [UUID]

    public init(_ document: CanvasDocument) {
        var byID: [UUID: TabGroup] = [:]
        for group in document.groups where byID[group.id] == nil { byID[group.id] = group }
        var parent: [UUID: UUID] = [:]
        for group in document.groups {
            for member in group.members where member != group.id && parent[member] == nil { parent[member] = group.id }
        }
        self.byID = byID
        self.parent = parent
        func depth(_ id: UUID) -> Int {
            var d = 0, current = parent[id]
            var seen: Set<UUID> = [id]
            while let p = current, seen.insert(p).inserted { d += 1; current = parent[p] }
            return d
        }
        ordered = document.groups.map(\.id).filter { byID[$0] != nil }.sorted { depth($0) < depth($1) }
    }

    /// Groups containing `id`, innermost first.
    public func ancestors(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var current = parent[id]
        var seen: Set<UUID> = [id]
        while let p = current, seen.insert(p).inserted {
            result.append(p)
            current = parent[p]
        }
        return result
    }

    /// Nesting depth: 0 for a top-level group.
    public func depth(of id: UUID) -> Int { ancestors(of: id).count }

    /// Every tab and drawing inside `groupID`, including those in nested groups.
    public func contents(of groupID: UUID) -> [UUID] {
        var result: [UUID] = []
        var seen: Set<UUID> = []
        func visit(_ id: UUID) {
            guard seen.insert(id).inserted else { return }
            if let group = byID[id] {
                group.members.forEach(visit)
            } else {
                result.append(id)
            }
        }
        visit(groupID)
        return result.filter { $0 != groupID }
    }

    /// `groupID` and every group nested in it.
    public func subgroups(of groupID: UUID) -> Set<UUID> {
        var result: Set<UUID> = []
        func visit(_ id: UUID) {
            guard byID[id] != nil, result.insert(id).inserted else { return }
            byID[id]?.members.forEach(visit)
        }
        visit(groupID)
        return result
    }

    /// The group's rectangle: its members' frames (nested groups included) plus `padding`.
    /// `frame` returns nil for members that are hidden or gone; an empty group has no bounds.
    public func bounds(of groupID: UUID, padding: CGFloat, frame: (UUID) -> CGRect?) -> CGRect? {
        var seen: Set<UUID> = []
        func visit(_ id: UUID) -> CGRect? {
            guard seen.insert(id).inserted else { return nil }
            guard let group = byID[id] else { return frame(id) }
            var union: CGRect?
            for member in group.members {
                guard let r = visit(member) else { continue }
                union = union.map { $0.union(r) } ?? r
            }
            return union?.insetBy(dx: -padding, dy: -padding)
        }
        return visit(groupID)
    }
}

public extension CanvasDocument {
    /// Groups `ids` (tabs, drawings, groups). If they all sit in the same group, the new group is
    /// nested there; otherwise they leave their groups for the new one. Returns the new group's id.
    @discardableResult
    mutating func group(_ ids: [UUID], title: String, color: String? = nil) -> UUID? {
        let index = GroupIndex(self)
        let known = Set(nodes.map(\.id)).union(annotations.map(\.id)).union(index.byID.keys)
        var members: [UUID] = []
        var seen = Set<UUID>()
        for id in ids where known.contains(id) && seen.insert(id).inserted { members.append(id) }
        // A group and something inside it: keep only the outer one.
        members.removeAll { id in index.ancestors(of: id).contains { seen.contains($0) } }
        guard !members.isEmpty else { return nil }
        let parents = Set(members.map { index.parent[$0] })
        let container = parents.count == 1 ? parents.first! : nil
        let new = TabGroup(title: title, color: color, members: members)
        let moving = Set(members)
        for g in groups.indices { groups[g].members.removeAll { moving.contains($0) } }
        if let container, let g = groups.firstIndex(where: { $0.id == container }) {
            groups[g].members.append(new.id)
        }
        groups.append(new)
        return new.id
    }

    /// Removes a group; its members move to the group around it, if any.
    mutating func ungroup(_ groupID: UUID) {
        guard let removed = groups.first(where: { $0.id == groupID }) else { return }
        let outer = GroupIndex(self).parent[groupID]
        groups.removeAll { $0.id == groupID }
        if let outer, let g = groups.firstIndex(where: { $0.id == outer }) {
            let at = groups[g].members.firstIndex(of: groupID) ?? groups[g].members.endIndex
            groups[g].members.removeAll { $0 == groupID }
            groups[g].members.insert(contentsOf: removed.members, at: min(at, groups[g].members.endIndex))
        }
        pruneGroups()
    }

    /// Moves `ids` into `groupID` (out of any other group). Refuses to put a group inside itself.
    mutating func add(_ ids: [UUID], toGroup groupID: UUID) {
        let index = GroupIndex(self)
        guard index.byID[groupID] != nil else { return }
        let inside = index.ancestors(of: groupID) + [groupID]
        let moving = ids.filter { !inside.contains($0) }
        guard !moving.isEmpty else { return }
        let set = Set(moving)
        for g in groups.indices { groups[g].members.removeAll { set.contains($0) } }
        if let g = groups.firstIndex(where: { $0.id == groupID }) {
            groups[g].members.append(contentsOf: moving)
        }
        pruneGroups()
    }

    /// Takes `ids` out of their groups.
    mutating func removeFromGroups(_ ids: Set<UUID>) {
        for g in groups.indices { groups[g].members.removeAll { ids.contains($0) } }
        pruneGroups()
    }

    /// Drops members that no longer exist, duplicate memberships and nesting cycles, then empty groups.
    mutating func pruneGroups() {
        guard !groups.isEmpty else { return }
        var seenGroups = Set<UUID>()
        groups.removeAll { !seenGroups.insert($0.id).inserted }
        let things = Set(nodes.map(\.id)).union(annotations.map(\.id))
        var changed = true
        while changed {
            changed = false
            let groupIDs = Set(groups.map(\.id))
            var claimed = Set<UUID>()
            for g in groups.indices {
                let before = groups[g].members.count
                let own = groups[g].id
                groups[g].members.removeAll { id in
                    id == own || !(things.contains(id) || groupIDs.contains(id)) || !claimed.insert(id).inserted
                }
                if groups[g].members.count != before { changed = true }
            }
            // Break cycles: a group that contains itself through nesting loses that link.
            let index = GroupIndex(self)
            for g in groups.indices {
                let own = groups[g].id
                let cyclic = groups[g].members.filter { index.subgroups(of: $0).contains(own) }
                if !cyclic.isEmpty {
                    groups[g].members.removeAll { cyclic.contains($0) }
                    changed = true
                }
            }
            let empty = Set(groups.filter(\.members.isEmpty).map(\.id))
            if !empty.isEmpty {
                groups.removeAll { empty.contains($0.id) }
                changed = true
            }
        }
    }
}
