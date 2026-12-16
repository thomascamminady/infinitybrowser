import Foundation

/// The tabs you went to, in order, so Back and Forward can take you between tabs the way they take
/// you between pages: back to the tab you were reading before you jumped, or opened a link from.
/// A tab is visited when it becomes the one you're on (clicked, zoomed to, filling the window).
public struct TabTrail: Equatable, Sendable {
    public private(set) var visits: [UUID] = []
    /// Where in `visits` you are; moves when you go back and forward.
    public private(set) var position = -1
    public static let limit = 200

    public init() {}

    /// The tab you're on, as far as the trail knows.
    public var current: UUID? { visits.indices.contains(position) ? visits[position] : nil }

    /// You went to `id`. Going somewhere new drops what was ahead, as in a browser's history.
    public mutating func visit(_ id: UUID) {
        guard current != id else { return }
        if position < visits.count - 1 { visits.removeSubrange((position + 1)...) }
        visits.append(id)
        if visits.count > Self.limit { visits.removeFirst(visits.count - Self.limit) }
        position = visits.count - 1
    }

    /// Goes back to a tab that isn't on the trail before the current one (the tab the current one
    /// was opened from): it goes in just before it, so Forward comes back.
    public mutating func back(to id: UUID) {
        guard current != id else { return }
        guard position >= 0 else { return visit(id) }
        visits.insert(id, at: position)
        if visits.count > Self.limit {
            let excess = visits.count - Self.limit
            visits.removeFirst(excess)
            position -= excess
        }
    }

    /// The tab Back would go to (one that still exists), without going there.
    public func previous(existing: (UUID) -> Bool) -> UUID? {
        step(-1, existing: existing).map { visits[$0] }
    }

    /// The tab Forward would go to.
    public func next(existing: (UUID) -> Bool) -> UUID? {
        step(1, existing: existing).map { visits[$0] }
    }

    /// Goes back one tab, skipping tabs that were closed since.
    public mutating func back(existing: (UUID) -> Bool) -> UUID? {
        guard let i = step(-1, existing: existing) else { return nil }
        position = i
        return visits[i]
    }

    public mutating func forward(existing: (UUID) -> Bool) -> UUID? {
        guard let i = step(1, existing: existing) else { return nil }
        position = i
        return visits[i]
    }

    /// Tabs you were on, most recent first, each once, for the tab switcher.
    public func recent(excluding: UUID? = nil, existing: (UUID) -> Bool) -> [UUID] {
        var seen: Set<UUID> = excluding.map { [$0] } ?? []
        var result: [UUID] = []
        for id in visits.reversed() where existing(id) && seen.insert(id).inserted {
            result.append(id)
        }
        return result
    }

    private func step(_ direction: Int, existing: (UUID) -> Bool) -> Int? {
        var i = position + direction
        while visits.indices.contains(i) {
            if existing(visits[i]), visits[i] != current { return i }
            i += direction
        }
        return nil
    }
}

/// Whether a scroll gesture pans the canvas or scrolls the page under the pointer. It is decided
/// once, when the gesture starts, and kept until the next one, momentum included: a page sliding
/// under the pointer while you pan doesn't take over the scroll, and scrolling a page doesn't
/// turn into a pan when the pointer drifts off it.
public struct ScrollLatch: Sendable {
    public enum Target: Sendable, Equatable { case canvas, page }

    /// A mouse wheel has no gesture phases: clicks this close together are one gesture.
    public static let wheelGap: TimeInterval = 0.35

    private var target: Target?
    private var lastEvent: TimeInterval = -.infinity

    public init() {}

    /// - Parameters:
    ///   - beginsGesture: the event starts a trackpad gesture (its phase is may-begin or began).
    ///   - hasPhases: the event belongs to a trackpad gesture or its momentum (not a mouse wheel).
    ///   - decide: where the gesture should go, asked only when one starts.
    public mutating func target(at time: TimeInterval, beginsGesture: Bool, hasPhases: Bool, decide: () -> Target) -> Target {
        let starts = beginsGesture || target == nil || (!hasPhases && time - lastEvent > Self.wheelGap)
        lastEvent = time
        if starts { target = decide() }
        return target ?? .canvas
    }
}

// MARK: - Unread tabs

extension CanvasDocument {
    /// Every tab in the order you'd read them: tree by tree in the order they were started, each
    /// tree from its first tab down, a tab's children (in the order they were opened) right after it.
    public var readingOrder: [UUID] {
        let index = self.index
        var order: [UUID] = []
        var seen: Set<UUID> = []
        for root in rootsInOrder {
            var stack = [root.id]
            while let id = stack.popLast() {
                guard seen.insert(id).inserted else { continue }
                order.append(id)
                stack.append(contentsOf: index.children(of: id).map(\.id).reversed())
            }
        }
        return order
    }

    /// Undo brings back the canvas as it was, but not what you have read since: every tab keeps
    /// the read state it has in `current`.
    public mutating func keepReadState(of current: CanvasDocument) {
        let now = Dictionary(current.nodes.map { ($0.id, $0.isUnread) }, uniquingKeysWith: { a, _ in a })
        for i in nodes.indices { if let unread = now[nodes[i].id] { nodes[i].isUnread = unread } }
    }

    /// The unread tab to go to next from `current`: the first after it in reading order (so the
    /// pages opened from it come first), wrapping around; without a current tab, the first one.
    public func nextUnread(after current: UUID?) -> UUID? {
        let unread = Set(nodes.lazy.filter(\.isUnread).map(\.id))
        guard !unread.isEmpty else { return nil }
        let order = readingOrder
        let start = current.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        for offset in 0..<order.count {
            let id = order[(start + offset) % order.count]
            if id != current, unread.contains(id) { return id }
        }
        return nil
    }
}

extension CanvasDocument {
    /// The tab a link from `parent` to `url` opened before, if it still shows that page: opening
    /// the link again goes back to it instead of making a copy.
    public func openedChild(of parent: UUID, url: String) -> UUID? {
        index.children(of: parent).first { URLInput.sameAddress($0.url, url) }?.id
    }
}
