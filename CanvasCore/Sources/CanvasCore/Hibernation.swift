import Foundation

/// Decides which loaded tabs to unload so that at most `maxLive` stay in memory.
public enum HibernationPolicy {
    public struct Tab: Sendable, Equatable {
        public var id: UUID
        /// When the tab was last on screen (any monotonic clock).
        public var lastSeen: Double
        public var onScreen: Bool
        /// Active, selected or otherwise in use: never hibernated.
        public var pinned: Bool

        public init(id: UUID, lastSeen: Double, onScreen: Bool, pinned: Bool = false) {
            self.id = id
            self.lastSeen = lastSeen
            self.onScreen = onScreen
            self.pinned = pinned
        }
    }

    /// The tabs to hibernate, least recently seen first. Only off-screen, unpinned tabs that have
    /// been out of sight for at least `minimumAge` qualify; `maxLive` of 0 disables hibernation.
    public static func tabsToHibernate(_ live: [Tab], maxLive: Int, minimumAge: Double, now: Double) -> [UUID] {
        guard maxLive > 0, live.count > maxLive else { return [] }
        return live
            .filter { !$0.pinned && !$0.onScreen && now - $0.lastSeen >= minimumAge }
            .sorted { $0.lastSeen < $1.lastSeen }
            .prefix(live.count - maxLive)
            .map(\.id)
    }
}
