import Foundation

/// Every canvas on disk, which ones are open and in which window, kept in Canvases.json in the
/// data folder.
///
/// A window shows its canvases as tabs. Closing a canvas keeps it so it can come back from
/// History ▸ Recently Closed Canvases; only a canvas with nothing worth keeping is forgotten. The
/// last window to close keeps its canvases open, so quitting by closing it brings them back at launch.
public struct CanvasLibrary: Codable, Equatable, Sendable {
    /// The canvas in the data folder itself (the only one before windows existed).
    public static let mainID = "main"

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var tabCount: Int
        public var isOpen: Bool
        public var lastUsed: Date

        public init(id: String, name: String = "", tabCount: Int = 0, isOpen: Bool = false, lastUsed: Date = Date()) {
            self.id = id
            self.name = name
            self.tabCount = tabCount
            self.isOpen = isOpen
            self.lastUsed = lastUsed
        }

        /// "Name — 8 tabs", for menus.
        public var menuTitle: String {
            let name = name.isEmpty ? "Canvas" : name
            switch tabCount {
            case 0: return name
            case 1: return "\(name) — 1 tab"
            default: return "\(name) — \(tabCount) tabs"
            }
        }
    }

    /// A window and the canvases in its tab bar, in order.
    public struct WindowLayout: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var canvases: [String]
        /// The canvas in front.
        public var selected: String?

        public init(id: String = "window-" + UUID().uuidString, canvases: [String], selected: String? = nil) {
            self.id = id
            self.canvases = canvases
            self.selected = selected
        }
    }

    public var canvases: [Entry]
    /// The open windows, for the next launch.
    public var windows: [WindowLayout]

    public init(canvases: [Entry] = [], windows: [WindowLayout] = []) {
        self.canvases = canvases
        self.windows = windows
    }

    private enum CodingKeys: String, CodingKey { case canvases, windows }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        canvases = try c.decodeIfPresent([Entry].self, forKey: .canvases) ?? []
        windows = (try? c.decodeIfPresent([WindowLayout].self, forKey: .windows)) ?? []
    }

    /// Canvases to open at launch; the main canvas when none.
    public var openAtLaunch: [String] { launchWindows.flatMap(\.canvases) }

    /// The windows to open at launch, each with its canvases. Open canvases no window lists
    /// (from before canvases were tabs) join the first window, so they all open as tabs of one.
    public var launchWindows: [WindowLayout] {
        let open = canvases.filter(\.isOpen).map(\.id)
        guard !open.isEmpty else { return [WindowLayout(id: windows.first?.id ?? "window-main", canvases: [Self.mainID])] }
        var placed = Set<String>()
        var layouts: [WindowLayout] = windows.compactMap { window in
            var window = window
            window.canvases = window.canvases.filter { open.contains($0) && placed.insert($0).inserted }
            guard !window.canvases.isEmpty else { return nil }
            if let selected = window.selected, !window.canvases.contains(selected) { window.selected = nil }
            return window
        }
        let unplaced = open.filter { !placed.contains($0) }
        if !unplaced.isEmpty {
            if layouts.isEmpty { layouts = [WindowLayout(id: "window-main", canvases: [])] }
            layouts[0].canvases += unplaced
        }
        return layouts
    }

    /// Canvases without a window, most recently used first.
    public var recentlyClosed: [Entry] {
        canvases.filter { !$0.isOpen }.sorted { $0.lastUsed > $1.lastUsed }
    }

    public func entry(_ id: String) -> Entry? { canvases.first { $0.id == id } }

    /// A window opened on `id`.
    public mutating func opened(_ id: String, now: Date = Date()) {
        if let i = canvases.firstIndex(where: { $0.id == id }) {
            canvases[i].isOpen = true
            canvases[i].lastUsed = now
        } else {
            canvases.append(Entry(id: id, isOpen: true, lastUsed: now))
        }
    }

    /// The canvas was saved: remember what to call it.
    public mutating func describe(_ id: String, name: String, tabCount: Int) {
        guard let i = canvases.firstIndex(where: { $0.id == id }) else { return }
        canvases[i].name = name
        canvases[i].tabCount = tabCount
    }

    /// The window on `id` closed. Returns true when the canvas should be deleted: it is blank and
    /// not the main canvas. With `othersOpen` false (the last window, so the app is quitting) the
    /// canvas stays marked open, to come back at the next launch.
    @discardableResult
    public mutating func closed(_ id: String, name: String, tabCount: Int, isBlank: Bool, othersOpen: Bool,
                                now: Date = Date()) -> Bool {
        if isBlank, id != Self.mainID {
            canvases.removeAll { $0.id == id }
            return true
        }
        if canvases.firstIndex(where: { $0.id == id }) == nil { canvases.append(Entry(id: id)) }
        let i = canvases.firstIndex { $0.id == id }!
        canvases[i].name = name
        canvases[i].tabCount = tabCount
        canvases[i].isOpen = !othersOpen
        canvases[i].lastUsed = now
        return false
    }

    /// A canvas whose files are gone.
    public mutating func forget(_ id: String) { canvases.removeAll { $0.id == id } }

    // MARK: Files

    /// Where a canvas keeps its files: the data folder for the main canvas, a folder of its own
    /// under Canvases/ for the others.
    public static func directory(for id: String, in dataDirectory: URL) -> URL {
        id == mainID ? dataDirectory : dataDirectory.appendingPathComponent("Canvases", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }

    public static func fileURL(in dataDirectory: URL) -> URL { dataDirectory.appendingPathComponent("Canvases.json") }

    public static func load(from dataDirectory: URL) -> CanvasLibrary {
        guard let data = try? Data(contentsOf: fileURL(in: dataDirectory)) else { return CanvasLibrary() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(CanvasLibrary.self, from: data)) ?? CanvasLibrary()
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

extension CanvasDocument {
    /// What to call the canvas in menus and its tab: the name it was given, or else the label or
    /// title of its first tree.
    public var name: String {
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { return title }
        return rootsInOrder.first?.displayName ?? "Empty Canvas"
    }

    /// The first tab of every tree, in the order the trees were started. Tabs without a creation
    /// time come from files written before tabs had one, so they are older than any that has one:
    /// they come first, in file order. (Otherwise one new tree would rename an old canvas.)
    public var rootsInOrder: [BrowserNode] {
        let ids = Set(nodes.map(\.id))
        let roots = nodes.enumerated().filter { $0.element.parentID.map { !ids.contains($0) } ?? true }
        return roots.sorted { a, b in
            switch (a.element.createdAt, b.element.createdAt) {
            case let (x?, y?) where x != y: x < y
            case (_?, nil): false
            case (nil, _?): true
            default: a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Nothing worth keeping: no drawings, no groups, and only blank tabs.
    public var isBlank: Bool {
        annotations.isEmpty && groups.isEmpty && nodes.allSatisfy { $0.url.isEmpty || $0.url == "about:blank" }
    }
}
