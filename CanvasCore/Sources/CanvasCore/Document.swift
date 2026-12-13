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

    public init(
        id: UUID = UUID(),
        parentID: UUID? = nil,
        frame: CGRect,
        url: String = "",
        title: String = "",
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.parentID = parentID
        self.frame = frame
        self.url = url
        self.title = title
        self.isCollapsed = isCollapsed
    }

    /// A short label for the tab: its title, else its host, else a placeholder.
    public var displayTitle: String {
        if !title.isEmpty { return title }
        if let host = URL(string: url)?.host(), !host.isEmpty { return host }
        return url.isEmpty ? "New Tab" : url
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
        fontFamily: FontFamily = .hand,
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

    public init(
        id: UUID = UUID(),
        kind: AnnotationKind,
        rect: CGRect = .zero,
        points: [CGPoint] = [],
        text: String = "",
        style: AnnotationStyle = AnnotationStyle(),
        seed: UInt64 = UInt64.random(in: 1 ... UInt64.max),
        layer: AnnotationLayer = .front,
        scale: CGFloat = 1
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
    }

    private enum CodingKeys: String, CodingKey { case id, kind, rect, points, text, style, seed, layer, scale }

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
    public var version: Int
    public var nodes: [BrowserNode]
    public var annotations: [Annotation]
    public var camera: Camera

    public init(
        version: Int = 1,
        nodes: [BrowserNode] = [],
        annotations: [Annotation] = [],
        camera: Camera = Camera(origin: CGPoint(x: -80, y: -120), zoom: 0.75)
    ) {
        self.version = version
        self.nodes = nodes
        self.annotations = annotations
        self.camera = camera
    }
}
