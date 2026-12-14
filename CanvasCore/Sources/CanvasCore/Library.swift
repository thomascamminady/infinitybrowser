import Foundation

/// Every canvas on disk and which ones had a window open, kept in Canvases.json in the data folder.
///
/// Each window shows one canvas. Closing a window keeps its canvas so it can come back from
/// History ▸ Recently Closed Windows; only a canvas with nothing worth keeping is forgotten. The
/// last window to close stays marked open, so quitting by closing it brings it back at launch.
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

    public var canvases: [Entry]

    public init(canvases: [Entry] = []) { self.canvases = canvases }

    /// Canvases to open at launch, in the order their windows opened; the main canvas when none.
    public var openAtLaunch: [String] {
        let open = canvases.filter(\.isOpen).map(\.id)
        return open.isEmpty ? [Self.mainID] : open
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
    /// What to call the canvas in menus and the window title: the label or title of its first tree.
    public var name: String {
        let roots = nodes.enumerated().filter { $0.element.parentID == nil || node($0.element.parentID!) == nil }
        let first = roots.min { a, b in
            switch (a.element.createdAt, b.element.createdAt) {
            case let (x?, y?) where x != y: x < y
            case (_?, nil): true
            case (nil, _?): false
            default: a.offset < b.offset
            }
        }
        guard let first else { return "Empty Canvas" }
        return first.element.displayName
    }

    /// Nothing worth keeping: no drawings, no groups, and only blank tabs.
    public var isBlank: Bool {
        annotations.isEmpty && groups.isEmpty && nodes.allSatisfy { $0.url.isEmpty || $0.url == "about:blank" }
    }
}
