import AppKit
import CanvasCore

/// Measures text annotations.
enum TextMetrics {
    static let padding: CGFloat = 4

    static func attributes(_ style: AnnotationStyle, centered: Bool = false, color: NSColor? = nil) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = centered ? .center : .left
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: Theme.font(style.fontFamily, size: style.fontSize),
            .foregroundColor: color ?? Theme.color(style.strokeColor),
            .paragraphStyle: paragraph,
        ]
    }

    static func size(text: String, style: AnnotationStyle) -> CGSize {
        let string = NSAttributedString(string: text.isEmpty ? " " : text, attributes: attributes(style))
        let box = string.boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                      options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(box.width) + padding * 2, height: ceil(box.height) + padding * 2)
    }

    static func size(of annotation: Annotation) -> CGSize {
        size(text: annotation.text, style: annotation.renderStyle)
    }
}

/// Caches the jittered paths of annotations: they only change when geometry or style changes,
/// so panning and zooming never regenerate them.
@MainActor
private enum PathCache {
    struct Entry { var key: Int; var stroke: CGPath; var fill: CGPath? }
    static var entries: [UUID: Entry] = [:]

    static func key(_ a: Annotation) -> Int {
        var hasher = Hasher()
        hasher.combine(a.kind)
        hasher.combine(a.seed)
        hasher.combine(a.style.sloppiness)
        hasher.combine(a.style.strokeWidth * a.scale)
        hasher.combine(a.style.fillStyle)
        hasher.combine(a.style.fillColor != nil)
        hasher.combine(a.rect.origin.x); hasher.combine(a.rect.origin.y)
        hasher.combine(a.rect.width); hasher.combine(a.rect.height)
        hasher.combine(a.points.count)
        for p in a.points { hasher.combine(p.x); hasher.combine(p.y) }
        return hasher.finalize()
    }

    static func paths(for a: Annotation, make: () -> (CGPath, CGPath?)) -> (CGPath, CGPath?) {
        let k = key(a)
        if let entry = entries[a.id], entry.key == k { return (entry.stroke, entry.fill) }
        let (stroke, fill) = make()
        if entries.count > 4000 { entries.removeAll() }
        entries[a.id] = Entry(key: k, stroke: stroke, fill: fill)
        return (stroke, fill)
    }
}

/// Draws annotations into a context whose transform already maps world coordinates to the view.
@MainActor
enum AnnotationRenderer {
    static func draw(_ annotation: Annotation, in ctx: CGContext, hideText: Bool = false, faded: Bool = false) {
        let style = annotation.renderStyle
        let roughness = CGFloat(style.sloppiness)
        let strokeColor = Theme.color(style.strokeColor).cgColor
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(style.opacity * (faded ? 0.25 : 1))
        ctx.setStrokeColor(strokeColor)
        ctx.setLineWidth(style.strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        applyDash(style, scale: annotation.scale, ctx)

        switch annotation.kind {
        case .rectangle, .ellipse, .diamond:
            let rect = annotation.rect
            let (path, hatch) = PathCache.paths(for: annotation) {
                let stroke: CGPath = switch annotation.kind {
                case .ellipse: Sketch.ellipse(rect, roughness: roughness, seed: annotation.seed)
                case .diamond: Sketch.diamond(rect, roughness: roughness, seed: annotation.seed)
                default: Sketch.rectangle(rect, roughness: roughness, seed: annotation.seed)
                }
                var hatch: CGPath?
                if annotation.style.fillColor != nil, annotation.style.fillStyle != .solid {
                    hatch = Sketch.hachure(in: rect, gap: max(style.strokeWidth * 4.5, 7 * annotation.scale), roughness: roughness,
                                           seed: annotation.seed, cross: annotation.style.fillStyle == .crossHatch)
                }
                return (stroke, hatch)
            }
            drawFill(annotation, hatch: hatch, in: ctx)
            ctx.addPath(path)
            ctx.strokePath()
            if !hideText, !annotation.text.isEmpty { drawLabel(annotation) }

        case .line, .arrow:
            guard annotation.points.count > 1 else { return }
            let (line, _) = PathCache.paths(for: annotation) {
                (Sketch.polyline(annotation.points, closed: false, roughness: roughness, seed: annotation.seed), nil)
            }
            ctx.addPath(line)
            ctx.strokePath()
            if annotation.kind == .arrow {
                ctx.setLineDash(phase: 0, lengths: [])
                let tip = annotation.points[annotation.points.count - 1]
                let from = annotation.points[annotation.points.count - 2]
                let length = tip.distance(to: from)
                let size = min(max(14 * annotation.scale, style.strokeWidth * 6), length * 0.5)
                let (left, right) = Sketch.arrowHead(tip: tip, from: from, size: size)
                var rng = SeededRandom(seed: annotation.seed &+ 7)
                let head = CGMutablePath()
                Sketch.addLine(head, from: left, to: tip, roughness: roughness * 0.5, rng: &rng)
                Sketch.addLine(head, from: right, to: tip, roughness: roughness * 0.5, rng: &rng)
                ctx.addPath(head)
                ctx.strokePath()
            }

        case .freehand:
            guard let first = annotation.points.first else { return }
            if annotation.points.count == 1 {
                let r = style.strokeWidth
                ctx.setFillColor(strokeColor)
                ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: 2 * r, height: 2 * r))
                return
            }
            ctx.setLineWidth(style.strokeWidth * 1.4)
            let (stroke, _) = PathCache.paths(for: annotation) { (Sketch.smoothPath(annotation.points), nil) }
            ctx.addPath(stroke)
            ctx.strokePath()

        case .text:
            guard !hideText else { return }
            let attributed = NSAttributedString(string: annotation.text, attributes: TextMetrics.attributes(style))
            attributed.draw(with: annotation.rect.insetBy(dx: TextMetrics.padding, dy: TextMetrics.padding),
                            options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
    }

    private static func applyDash(_ style: AnnotationStyle, scale: CGFloat, _ ctx: CGContext) {
        let w = style.strokeWidth
        switch style.dash {
        case .solid: ctx.setLineDash(phase: 0, lengths: [])
        case .dashed: ctx.setLineDash(phase: 0, lengths: [8 * scale + w * 2, 6 * scale + w * 2])
        case .dotted: ctx.setLineDash(phase: 0, lengths: [0.1, 5 * scale + w * 2])
        }
    }

    private static func drawFill(_ annotation: Annotation, hatch: CGPath?, in ctx: CGContext) {
        guard let fill = annotation.style.fillColor else { return }
        let color = Theme.color(fill).cgColor
        let outline = Sketch.outline(kind: annotation.kind, rect: annotation.rect)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineDash(phase: 0, lengths: [])
        switch annotation.style.fillStyle {
        case .solid:
            ctx.setFillColor(color)
            ctx.addPath(outline)
            ctx.fillPath()
        case .hachure, .crossHatch:
            ctx.addPath(outline)
            ctx.clip()
            guard let hatch else { return }
            ctx.setStrokeColor(color)
            ctx.setLineWidth(max(annotation.scale, annotation.renderStyle.strokeWidth * 0.75))
            ctx.addPath(hatch)
            ctx.strokePath()
        }
    }

    private static func drawLabel(_ annotation: Annotation) {
        let style = annotation.renderStyle
        let inset = annotation.rect.insetBy(dx: annotation.rect.width * (annotation.kind == .rectangle ? 0.06 : 0.16),
                                            dy: annotation.rect.height * (annotation.kind == .rectangle ? 0.06 : 0.16))
        let attributed = NSAttributedString(string: annotation.text, attributes: TextMetrics.attributes(style, centered: true))
        let measured = attributed.boundingRect(with: CGSize(width: inset.width, height: 100_000),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        let rect = CGRect(x: inset.minX, y: inset.midY - measured.height / 2, width: inset.width, height: measured.height)
        attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
