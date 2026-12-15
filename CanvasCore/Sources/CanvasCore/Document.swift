import CoreGraphics
import Foundation

// MARK: - Browser nodes

/// A browser tab living on the canvas. Tabs form a forest: a tab opened from another tab
/// becomes its child and is connected to it by an edge.
public struct BrowserNode: Codable, Equatable, Identifiable, Sendable {
    public static let defaultSize = CGSize(width: 1024, height: 720)
    public static let minimumSize = CGSize(width: 320, height: 220)

    public var id: UUID
    public var parentID: UUID?
    public var frame: CGRect
    public var url: String
    public var title: String
    public var isCollapsed: Bool
    /// The tab's color ("#RRGGBB"). On a root it also colors the edges of its whole tree.
    public var color: String?
    /// A name you give the tab, shown as a chip next to the page title.
    public var label: String?
    /// WebKit page zoom (1 = 100%).
    public var pageZoom: CGFloat
    public var createdAt: Date?
    /// Opened in the background and not looked at yet: it becomes read when it becomes the tab
    /// you're on. Saved only when true.
    public var isUnread = false
    /// A private tab browses with its own throwaway cookies and storage, and it is never written to
    /// disk: not in the canvas file, its history, or the search index. Never encoded.
    public var isPrivate = false

    public init(
        id: UUID = UUID(),
        parentID: UUID? = nil,
        frame: CGRect,
        url: String = "",
        title: String = "",
        isCollapsed: Bool = false,
        color: String? = nil,
        pageZoom: CGFloat = 1,
        createdAt: Date? = nil,
        label: String? = nil,
        isPrivate: Bool = false,
        isUnread: Bool = false
    ) {
        self.isPrivate = isPrivate
        self.isUnread = isUnread
        self.id = id
        self.parentID = parentID
        self.frame = frame
        self.url = url
        self.title = title
        self.isCollapsed = isCollapsed
        self.color = color
        self.label = label
        self.pageZoom = pageZoom
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey { case id, parentID, frame, url, title, isCollapsed, color, label, pageZoom, createdAt, isUnread }

    /// Tolerant: only `id` and `frame` are required, so files from older and newer versions load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        frame = try c.decode(CGRect.self, forKey: .frame)
        parentID = try? c.decodeIfPresent(UUID.self, forKey: .parentID)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        isCollapsed = (try? c.decodeIfPresent(Bool.self, forKey: .isCollapsed)) ?? false
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        label = try? c.decodeIfPresent(String.self, forKey: .label)
        pageZoom = (try? c.decodeIfPresent(CGFloat.self, forKey: .pageZoom)) ?? 1
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        isUnread = (try? c.decodeIfPresent(Bool.self, forKey: .isUnread)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encode(frame, forKey: .frame)
        try c.encode(url, forKey: .url)
        try c.encode(title, forKey: .title)
        try c.encode(isCollapsed, forKey: .isCollapsed)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encode(pageZoom, forKey: .pageZoom)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        // Read is the usual case: only an unread tab says so in the file.
        if isUnread { try c.encode(true, forKey: .isUnread) }
    }

    /// A short label for the tab: its title, else its host, else a placeholder.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        if let host = URL(string: url)?.host(), !host.isEmpty { return host }
        return url.isEmpty ? "New Tab" : url
    }

    /// The label you gave the tab if any, else `displayTitle`.
    public var displayName: String {
        if let label, !label.isEmpty { return label }
        return displayTitle
    }
}

// MARK: - Annotations

public enum AnnotationKind: String, Codable, CaseIterable, Sendable {
    case rectangle, ellipse, diamond, line, arrow, freehand, text

    /// Shapes are defined by a rectangle and can carry a centered label.
    public var isShape: Bool { self == .rectangle || self == .ellipse || self == .diamond }
    /// Linear annotations are defined by a polyline.
    public var isLinear: Bool { self == .line || self == .arrow || self == .freehand }
}

public enum FillStyle: String, Codable, CaseIterable, Sendable { case hachure, crossHatch, solid }
public enum StrokeDash: String, Codable, CaseIterable, Sendable { case solid, dashed, dotted }
public enum FontFamily: String, Codable, CaseIterable, Sendable { case hand, normal, code }
public enum AnnotationLayer: String, Codable, Sendable { case front, back }

public struct AnnotationStyle: Codable, Equatable, Sendable {
    /// `"ink"` (adapts to light/dark mode) or a `#RRGGBB` hex string.
    public var strokeColor: String
    /// `nil` means no fill.
    public var fillColor: String?
    public var fillStyle: FillStyle
    public var strokeWidth: CGFloat
    public var dash: StrokeDash
    /// 0 = architect (precise), 1 = artist, 2 = cartoonist.
    public var sloppiness: Int
    public var fontFamily: FontFamily
    public var fontSize: CGFloat
    public var opacity: CGFloat

    public init(
        strokeColor: String = "ink",
        fillColor: String? = nil,
        fillStyle: FillStyle = .hachure,
        strokeWidth: CGFloat = 2,
        dash: StrokeDash = .solid,
        sloppiness: Int = 1,
        fontFamily: FontFamily = .normal,
        fontSize: CGFloat = 28,
        opacity: CGFloat = 1
    ) {
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.fillStyle = fillStyle
        self.strokeWidth = strokeWidth
        self.dash = dash
        self.sloppiness = sloppiness
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.opacity = opacity
    }
}

/// A drawing on the canvas: shapes, arrows, freehand strokes and text.
public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: AnnotationKind
    /// Geometry for shapes and text.
    public var rect: CGRect
    /// Geometry for lines, arrows and freehand strokes.
    public var points: [CGPoint]
    /// Text content, or the label of a shape.
    public var text: String
    public var style: AnnotationStyle
    /// Seed for the hand-drawn jitter, so a shape looks the same every time it is drawn.
    public var seed: UInt64
    public var layer: AnnotationLayer
    /// Multiplier for stroke width and font size. Drawings made while zoomed out get a larger
    /// scale so they look the same on screen as at 100%.
    public var scale: CGFloat
    /// The tab this drawing belongs to (see Attachments.swift): it moves, hides and closes with it.
    public var tabID: UUID?
    /// For a line or arrow from one tab to another: the tab at its end. `tabID` is the one at its start.
    public var endTabID: UUID?
    /// The user detached it: it stays where it is on the canvas and never belongs to a tab.
    public var staysOnCanvas: Bool

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        rect: CGRect = .zero,
        points: [CGPoint] = [],
        text: String = "",
        style: AnnotationStyle = AnnotationStyle(),
        seed: UInt64 = UInt64.random(in: 1 ... UInt64.max),
        layer: AnnotationLayer = .front,
        scale: CGFloat = 1,
        tabID: UUID? = nil,
        endTabID: UUID? = nil,
        staysOnCanvas: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.points = points
        self.text = text
        self.style = style
        self.seed = seed
        self.layer = layer
        self.scale = scale
        self.tabID = tabID
        self.endTabID = endTabID
        self.staysOnCanvas = staysOnCanvas
    }

    private enum CodingKeys: String, CodingKey { case id, kind, rect, points, text, style, seed, layer, scale, tabID, endTabID, staysOnCanvas }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(rect, forKey: .rect)
        try c.encode(points, forKey: .points)
        try c.encode(text, forKey: .text)
        try c.encode(style, forKey: .style)
        try c.encode(seed, forKey: .seed)
        try c.encode(layer, forKey: .layer)
        try c.encode(scale, forKey: .scale)
        try c.encodeIfPresent(tabID, forKey: .tabID)
        try c.encodeIfPresent(endTabID, forKey: .endTabID)
        if staysOnCanvas { try c.encode(true, forKey: .staysOnCanvas) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(AnnotationKind.self, forKey: .kind)
        rect = try c.decodeIfPresent(CGRect.self, forKey: .rect) ?? .zero
        points = try c.decodeIfPresent([CGPoint].self, forKey: .points) ?? []
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        style = try c.decodeIfPresent(AnnotationStyle.self, forKey: .style) ?? AnnotationStyle()
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? 1
        layer = try c.decodeIfPresent(AnnotationLayer.self, forKey: .layer) ?? .front
        scale = try c.decodeIfPresent(CGFloat.self, forKey: .scale) ?? 1
        tabID = try? c.decodeIfPresent(UUID.self, forKey: .tabID)
        endTabID = try? c.decodeIfPresent(UUID.self, forKey: .endTabID)
        staysOnCanvas = (try? c.decodeIfPresent(Bool.self, forKey: .staysOnCanvas)) ?? false
    }

    /// The style as rendered: stroke width and font size multiplied by `scale`.
    public var renderStyle: AnnotationStyle {
        var s = style
        s.strokeWidth *= scale
        s.fontSize *= scale
        return s
    }

    public var bounds: CGRect {
        kind.isLinear ? CGRect.boundingBox(of: points) : rect
    }

    public mutating func translate(by delta: CGPoint) {
        rect = rect.translated(by: delta)
        points = points.map { $0 + delta }
    }

    /// Scales the annotation so that its current bounds `from` become `to`.
    public mutating func map(from: CGRect, to: CGRect) {
        if kind.isLinear {
            points = points.map { from.map($0, to: to) }
        } else {
            if kind == .text, from.height > 0 {
                style.fontSize = max(6, style.fontSize * to.height / from.height)
            }
            rect = to
        }
    }
}

// MARK: - Document

public struct CanvasDocument: Codable, Equatable, Sendable {
    /// 3: drawings belong to tabs. Older files get their drawings attached once, on load.
    public static let currentVersion = 3

    public var version: Int
    public var nodes: [BrowserNode]
    public var annotations: [Annotation]
    public var camera: Camera
    /// The tab that had keyboard focus, restored on launch.
    public var activeNodeID: UUID?
    /// Recently closed tabs (newest last), for Reopen Closed Tab.
    public var closedTabs: [ClosedTabs]
    /// Named regions around tabs and drawings; they can nest.
    public var groups: [TabGroup]
    /// The tab shown in focus mode when the canvas was saved, if any.
    public var focusModeTabID: UUID?
    /// The name the user gave the canvas; without one it is named after its first tree.
    public var title: String?

    public init(
        version: Int = CanvasDocument.currentVersion,
        nodes: [BrowserNode] = [],
        annotations: [Annotation] = [],
        camera: Camera = Camera(origin: CGPoint(x: -80, y: -120), zoom: 0.75),
        activeNodeID: UUID? = nil,
        closedTabs: [ClosedTabs] = [],
        groups: [TabGroup] = []
    ) {
        self.version = version
        self.nodes = nodes
        self.annotations = annotations
        self.camera = camera
        self.activeNodeID = activeNodeID
        self.closedTabs = closedTabs
        self.groups = groups
    }

    private enum CodingKeys: String, CodingKey { case version, nodes, annotations, camera, activeNodeID, closedTabs, groups, focusModeTabID, title }

    /// Lossy: a damaged tab or drawing is skipped instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        nodes = (try c.decodeIfPresent(LossyArray<BrowserNode>.self, forKey: .nodes))?.elements ?? []
        annotations = (try? c.decodeIfPresent(LossyArray<Annotation>.self, forKey: .annotations))?.elements ?? []
        camera = (try? c.decodeIfPresent(Camera.self, forKey: .camera)) ?? Camera(origin: CGPoint(x: -80, y: -120), zoom: 0.75)
        activeNodeID = try? c.decodeIfPresent(UUID.self, forKey: .activeNodeID)
        closedTabs = (try? c.decodeIfPresent(LossyArray<ClosedTabs>.self, forKey: .closedTabs))?.elements ?? []
        groups = (try? c.decodeIfPresent(LossyArray<TabGroup>.self, forKey: .groups))?.elements ?? []
        focusModeTabID = try? c.decodeIfPresent(UUID.self, forKey: .focusModeTabID)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        if version < 3 { attachDrawings(Set(annotations.map(\.id))) }
        version = max(version, CanvasDocument.currentVersion)
    }

    /// Replaces non-finite numbers (which JSON cannot store) and absurd sizes, drops duplicate ids
    /// and breaks parent cycles, so that saving can never fail and loading never crashes.
    public func sanitized() -> CanvasDocument {
        func finite(_ v: CGFloat, _ fallback: CGFloat = 0) -> CGFloat { v.isFinite ? v : fallback }
        func clean(_ r: CGRect, minimum: CGSize) -> CGRect {
            CGRect(x: clamp(finite(r.origin.x), -1e7, 1e7), y: clamp(finite(r.origin.y), -1e7, 1e7),
                   width: clamp(finite(r.width, minimum.width), minimum.width, 1e5),
                   height: clamp(finite(r.height, minimum.height), minimum.height, 1e5))
        }
        var doc = self
        var seen = Set<UUID>()
        doc.nodes = nodes.filter { seen.insert($0.id).inserted }.map { node in
            var n = node
            n.frame = clean(node.frame, minimum: CGSize(width: 40, height: 40))
            n.pageZoom = clamp(finite(node.pageZoom, 1), 0.25, 5)
            if n.parentID == n.id { n.parentID = nil }
            return n
        }
        // Break parent cycles: walk up from every node; a revisit means a cycle.
        let ids = Set(doc.nodes.map(\.id))
        var parentOf = Dictionary(doc.nodes.map { ($0.id, $0.parentID) }, uniquingKeysWith: { a, _ in a })
        for i in doc.nodes.indices {
            var visited: Set<UUID> = [doc.nodes[i].id]
            var current = parentOf[doc.nodes[i].id] ?? nil
            while let p = current, ids.contains(p) {
                if !visited.insert(p).inserted {
                    doc.nodes[i].parentID = nil
                    parentOf[doc.nodes[i].id] = .some(nil)
                    break
                }
                current = parentOf[p] ?? nil
            }
        }
        var seenAnnotations = Set<UUID>()
        doc.annotations = annotations.filter { seenAnnotations.insert($0.id).inserted }.map { a in
            var a = a
            a.rect = CGRect(x: finite(a.rect.minX), y: finite(a.rect.minY), width: finite(a.rect.width), height: finite(a.rect.height))
            a.points = a.points.filter { $0.x.isFinite && $0.y.isFinite }
            a.scale = clamp(finite(a.scale, 1), 0.01, 100)
            a.style.strokeWidth = finite(a.style.strokeWidth, 2)
            a.style.fontSize = finite(a.style.fontSize, 28)
            a.style.opacity = clamp(finite(a.style.opacity, 1), 0, 1)
            a.keepAttachments(to: ids)
            return a
        }
        let zoom = finite(camera.zoom, 1)
        doc.camera = Camera(origin: CGPoint(x: clamp(finite(camera.origin.x), -1e7, 1e7), y: clamp(finite(camera.origin.y), -1e7, 1e7)),
                            zoom: zoom > 0 ? zoom : 1)
        if let active = activeNodeID, !ids.contains(active) { doc.activeNodeID = nil }
        doc.closedTabs = closedTabs.map { entry in
            var e = entry
            e.nodes = entry.nodes.map { var n = $0; n.frame = clean(n.frame, minimum: CGSize(width: 40, height: 40)); n.pageZoom = clamp(finite(n.pageZoom, 1), 0.25, 5); return n }
            return e
        }
        doc.pruneGroups()
        return doc
    }
}

/// Tabs closed together (a tab and possibly its subtree), remembered for Reopen Closed Tab.
public struct ClosedTabs: Codable, Equatable, Sendable {
    public var nodes: [BrowserNode]
    public var closedAt: Date
    /// Children that stayed open and moved up to the grandparent: child id → the closed tab it belonged to.
    /// Reopening puts them back.
    public var adoptedChildren: [UUID: UUID]
    /// The group each closed tab (or drawing) was in, so reopening puts it back.
    public var groupOf: [UUID: UUID]
    /// The drawings that belonged to the closed tabs; they come back with them.
    public var annotations: [Annotation]

    public init(nodes: [BrowserNode], closedAt: Date = Date(), adoptedChildren: [UUID: UUID] = [:], groupOf: [UUID: UUID] = [:],
                annotations: [Annotation] = []) {
        self.nodes = nodes
        self.closedAt = closedAt
        self.adoptedChildren = adoptedChildren
        self.groupOf = groupOf
        self.annotations = annotations
    }

    private enum CodingKeys: String, CodingKey { case nodes, closedAt, adoptedChildren, groupOf, annotations }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decode(LossyArray<BrowserNode>.self, forKey: .nodes).elements
        closedAt = (try? c.decodeIfPresent(Date.self, forKey: .closedAt)) ?? Date(timeIntervalSince1970: 0)
        adoptedChildren = (try? c.decodeIfPresent([UUID: UUID].self, forKey: .adoptedChildren)) ?? [:]
        groupOf = (try? c.decodeIfPresent([UUID: UUID].self, forKey: .groupOf)) ?? [:]
        annotations = (try? c.decodeIfPresent(LossyArray<Annotation>.self, forKey: .annotations))?.elements ?? []
    }
}

public extension CanvasDocument {
    var privateTabIDs: Set<UUID> { Set(nodes.lazy.filter(\.isPrivate).map(\.id)) }

    /// The canvas as it may be written: private tabs left out, open or recently closed. Their
    /// children move up to the nearest tab that stays, as when a tab is closed.
    func withoutPrivateTabs() -> CanvasDocument {
        let hidden = privateTabIDs
        guard !hidden.isEmpty || closedTabs.contains(where: { $0.nodes.contains(where: \.isPrivate) }) else { return self }
        var doc = self
        doc.removeNodes(hidden)
        if let active = doc.activeNodeID, hidden.contains(active) { doc.activeNodeID = nil }
        if let focused = doc.focusModeTabID, hidden.contains(focused) { doc.focusModeTabID = nil }
        doc.closedTabs = doc.closedTabs.compactMap { entry in
            let kept = entry.nodes.filter { !$0.isPrivate }
            guard !kept.isEmpty else { return nil }
            let keptIDs = Set(kept.map(\.id))
            var entry = entry
            entry.nodes = kept
            entry.adoptedChildren = entry.adoptedChildren.filter { keptIDs.contains($0.value) && !hidden.contains($0.key) }
            let closedPrivate = Set(entry.nodes.filter(\.isPrivate).map(\.id))
            entry.annotations = entry.annotations.filter { !$0.tabIDs.contains(where: { hidden.contains($0) || closedPrivate.contains($0) }) }
            let keptDrawings = Set(entry.annotations.map(\.id))
            entry.groupOf = entry.groupOf.filter { keptIDs.contains($0.key) || keptDrawings.contains($0.key) }
            return entry
        }
        return doc
    }

    /// Closes `ids`, remembering them (and which open children they had) for `reopenLastClosed`.
    mutating func close(_ ids: Set<UUID>, remember limit: Int, now: Date = Date()) {
        guard !ids.isEmpty else { return }
        let closed = nodes.filter { ids.contains($0.id) }
        var adopted: [UUID: UUID] = [:]
        for node in nodes where !ids.contains(node.id) {
            if let parent = node.parentID, ids.contains(parent) { adopted[node.id] = parent }
        }
        // Their drawings close with them (removeNodes takes them away) and come back on reopen.
        let drawings = drawings(on: ids)
        let groupIndex = GroupIndex(self)
        var groupOf: [UUID: UUID] = [:]
        for id in closed.map(\.id) + drawings.map(\.id) { if let group = groupIndex.parent[id] { groupOf[id] = group } }
        removeNodes(ids)
        guard limit > 0, !closed.isEmpty else { return }
        closedTabs.append(ClosedTabs(nodes: closed, closedAt: now, adoptedChildren: adopted, groupOf: groupOf, annotations: drawings))
        if closedTabs.count > limit { closedTabs.removeFirst(closedTabs.count - limit) }
    }

    /// Brings back the most recently closed tabs where they were. Returns their ids (topmost first).
    @discardableResult
    mutating func reopenLastClosed() -> [UUID] {
        guard let entry = closedTabs.popLast() else { return [] }
        let reopened = Set(entry.nodes.map(\.id))
        var existing = Set(nodes.map(\.id))
        var restored: [UUID] = []
        for var node in entry.nodes where !existing.contains(node.id) {
            if let parent = node.parentID, !existing.contains(parent), !reopened.contains(parent) { node.parentID = nil }
            nodes.append(node)
            existing.insert(node.id)
            restored.append(node.id)
        }
        // Children that moved up when their parent closed go back to it (unless they were moved since).
        for (child, parent) in entry.adoptedChildren where existing.contains(parent) {
            guard let i = nodeIndex(child) else { continue }
            let originalGrandparent = entry.nodes.first { $0.id == parent }?.parentID
            if nodes[i].parentID == originalGrandparent || nodes[i].parentID == nil { nodes[i].parentID = parent }
        }
        // Their drawings, linked to the tabs that are still here.
        let drawingIDs = Set(annotations.map(\.id))
        var restoredDrawings: [UUID] = []
        for var drawing in entry.annotations where !drawingIDs.contains(drawing.id) {
            drawing.keepAttachments(to: existing)
            annotations.append(drawing)
            restoredDrawings.append(drawing.id)
        }
        // Back into their groups, if those still exist.
        for id in restored + restoredDrawings {
            guard let group = entry.groupOf[id], let g = groups.firstIndex(where: { $0.id == group }) else { continue }
            if !groups[g].members.contains(id) { groups[g].members.append(id) }
        }
        let index = TreeIndex(self)
        return restored.sorted { index.depth(of: $0) < index.depth(of: $1) }
    }
}

/// Decodes an array, skipping elements that fail to decode.
public struct LossyArray<Element: Decodable>: Decodable {
    public var elements: [Element]

    private struct Skip: Decodable {}

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                elements.append(element)
            } else {
                _ = try? container.decode(Skip.self)
            }
        }
        self.elements = elements
    }
}

extension LossyArray: Sendable where Element: Sendable {}
