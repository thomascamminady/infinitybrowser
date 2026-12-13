import CoreGraphics
import Foundation

/// Converts between the canvas and Excalidraw (https://excalidraw.com) scenes, so drawings can be
/// pasted in both directions and `.excalidraw` files opened and saved.
///
/// - Shapes, lines, arrows, freehand strokes and text map one to one (labels in shapes become
///   bound text, sloppiness becomes roughness, and so on).
/// - Frames become groups and groups become frames.
/// - Tabs export as linked cards and their edges as bound arrows. Both carry `customData`, so
///   they come back as tabs and tree edges when re-imported. Excalidraw embeds open as tabs.
/// - Rotation of shapes and images are not supported and are skipped (and counted).
public enum Excalidraw {
    public static let fileType = "excalidraw"
    public static let clipboardType = "excalidraw/clipboard"
    /// Excalidraw's default stroke; imported as "ink" so it adapts to dark mode.
    static let defaultInk = "#1e1e1e"

    public struct Scene: Sendable, Equatable {
        public var nodes: [BrowserNode] = []
        public var annotations: [Annotation] = []
        public var groups: [TabGroup] = []
        /// Elements that could not be represented (images, unknown types).
        public var skipped = 0

        public init(nodes: [BrowserNode] = [], annotations: [Annotation] = [], groups: [TabGroup] = [], skipped: Int = 0) {
            self.nodes = nodes
            self.annotations = annotations
            self.groups = groups
            self.skipped = skipped
        }

        public var isEmpty: Bool { nodes.isEmpty && annotations.isEmpty }

        public var bounds: CGRect? { (nodes.map(\.frame) + annotations.map(\.bounds)).unionRect }

        /// Moves everything by `delta`.
        public mutating func translate(by delta: CGPoint) {
            for i in nodes.indices { nodes[i].frame = nodes[i].frame.translated(by: delta) }
            for i in annotations.indices { annotations[i].translate(by: delta) }
        }
    }

    public enum ImportError: Error, LocalizedError {
        case notExcalidraw
        public var errorDescription: String? { "This isn't an Excalidraw scene." }
    }

    /// Whether `text` looks like Excalidraw JSON (a file or clipboard contents), without parsing all of it.
    public static func looksLikeScene(_ text: String) -> Bool {
        let head = text.prefix(400)
        return head.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") && head.contains("excalidraw")
    }

    // MARK: Import

    public static func parse(_ data: Data) throws -> Scene {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = root["type"] as? String, type == fileType || type == clipboardType,
              let elements = root["elements"] as? [[String: Any]]
        else { throw ImportError.notExcalidraw }
        return scene(from: elements.filter { ($0["isDeleted"] as? Bool) != true })
    }

    private static func scene(from elements: [[String: Any]]) -> Scene {
        var scene = Scene()
        var byID: [String: [String: Any]] = [:]
        for element in elements { if let id = element["id"] as? String { byID[id] = element } }
        // Bound text becomes the label of its container.
        var labels: [String: String] = [:]
        for element in elements where element["type"] as? String == "text" {
            if let container = element["containerId"] as? String, byID[container] != nil {
                labels[container] = (element["originalText"] as? String) ?? (element["text"] as? String) ?? ""
            }
        }
        var tabIDs: [String: UUID] = [:]   // Excalidraw id → tab
        var tabParents: [UUID: String] = [:]
        var memberIDs: [String: UUID] = [:] // Excalidraw id → imported tab or drawing
        var frames: [(id: String, title: String)] = []

        for element in elements {
            guard let type = element["type"] as? String, let id = element["id"] as? String else { continue }
            let custom = (element["customData"] as? [String: Any])?["infinityBrowser"] as? [String: Any]
            let frame = rect(element)
            switch type {
            case "frame", "magicframe":
                frames.append((id, (element["name"] as? String) ?? "Frame"))
                continue
            case "text" where (element["containerId"] as? String).flatMap({ byID[$0] }) != nil:
                continue // already a label
            case _ where custom?["kind"] as? String == "edge":
                continue // rebuilt from the tabs' parents
            default:
                break
            }
            if custom?["kind"] as? String == "tab" || type == "embeddable" || type == "iframe" {
                let url = (custom?["url"] as? String) ?? (element["link"] as? String) ?? ""
                var node = BrowserNode(frame: frame.size.width > 1 ? frame : CGRect(origin: frame.origin, size: BrowserNode.defaultSize),
                                       url: url, title: (custom?["title"] as? String) ?? "")
                node.label = custom?["label"] as? String
                node.color = custom?["color"] as? String
                tabIDs[id] = node.id
                memberIDs[id] = node.id
                if let parent = custom?["parent"] as? String { tabParents[node.id] = parent }
                scene.nodes.append(node)
                continue
            }
            guard let annotation = annotation(from: element, type: type, frame: frame, label: labels[id]) else {
                scene.skipped += 1
                continue
            }
            memberIDs[id] = annotation.id
            scene.annotations.append(annotation)
        }
        // Tree edges between imported tabs (parents refer to the exported tab ids).
        var exportedIDs: [String: UUID] = [:]
        for element in elements {
            guard let id = element["id"] as? String, let tab = tabIDs[id],
                  let custom = (element["customData"] as? [String: Any])?["infinityBrowser"] as? [String: Any],
                  let original = custom["id"] as? String else { continue }
            exportedIDs[original] = tab
        }
        for i in scene.nodes.indices {
            if let parent = tabParents[scene.nodes[i].id], let parentID = exportedIDs[parent] ?? tabIDs[parent],
               parentID != scene.nodes[i].id {
                scene.nodes[i].parentID = parentID
            }
        }
        // Frames → groups.
        for frame in frames {
            let members = elements.compactMap { element -> UUID? in
                guard element["frameId"] as? String == frame.id, let id = element["id"] as? String else { return nil }
                return memberIDs[id]
            }
            if !members.isEmpty { scene.groups.append(TabGroup(title: frame.title, members: members)) }
        }
        return scene
    }

    private static func annotation(from element: [String: Any], type: String, frame: CGRect, label: String?) -> Annotation? {
        let kind: AnnotationKind
        switch type {
        case "rectangle": kind = .rectangle
        case "ellipse": kind = .ellipse
        case "diamond": kind = .diamond
        case "line": kind = .line
        case "arrow": kind = .arrow
        case "freedraw": kind = .freehand
        case "text": kind = .text
        default: return nil
        }
        var style = AnnotationStyle()
        if let stroke = element["strokeColor"] as? String {
            style.strokeColor = stroke.lowercased() == defaultInk || stroke.lowercased() == "#000000" ? "ink" : stroke
        }
        if let fill = element["backgroundColor"] as? String, fill != "transparent", RGBA(hex: fill) != nil { style.fillColor = fill }
        switch element["fillStyle"] as? String {
        case "cross-hatch": style.fillStyle = .crossHatch
        case "solid": style.fillStyle = .solid
        default: style.fillStyle = .hachure
        }
        if let width = number(element["strokeWidth"]) { style.strokeWidth = max(0.5, width) }
        switch element["strokeStyle"] as? String {
        case "dashed": style.dash = .dashed
        case "dotted": style.dash = .dotted
        default: style.dash = .solid
        }
        if let roughness = number(element["roughness"]) { style.sloppiness = Int(roughness.rounded()).clamped(to: 0...2) }
        if let opacity = number(element["opacity"]) { style.opacity = (opacity / 100).clamped(to: 0...1) }
        if let size = number(element["fontSize"]) { style.fontSize = max(4, size) }
        switch Int(number(element["fontFamily"]) ?? 5) {
        case 2, 6, 7: style.fontFamily = .normal
        case 3: style.fontFamily = .code
        default: style.fontFamily = .hand
        }
        let seed = UInt64(max(1, number(element["seed"]) ?? 1))
        var annotation = Annotation(kind: kind, rect: frame, style: style, seed: seed)

        if kind.isLinear {
            let origin = frame.origin
            var points = ((element["points"] as? [[Any]]) ?? []).compactMap { pair -> CGPoint? in
                guard pair.count >= 2, let x = number(pair[0]), let y = number(pair[1]) else { return nil }
                return CGPoint(x: origin.x + x, y: origin.y + y)
            }
            // Linear elements can be rotated by turning their points about the element's center.
            if let angle = number(element["angle"]), angle != 0 {
                let center = CGPoint(x: frame.midX, y: frame.midY)
                points = points.map { $0.rotated(by: angle, around: center) }
            }
            guard points.count >= 2 else { return nil }
            if kind == .arrow {
                let end = element["endArrowhead"] as? String, start = element["startArrowhead"] as? String
                if end == nil, start != nil { points.reverse() } else if end == nil, start == nil { annotation.kind = .line }
            }
            annotation.points = points
        } else if kind == .text {
            annotation.text = (element["originalText"] as? String) ?? (element["text"] as? String) ?? ""
        } else {
            annotation.text = label ?? ""
        }
        return annotation
    }

    private static func rect(_ element: [String: Any]) -> CGRect {
        CGRect(x: number(element["x"]) ?? 0, y: number(element["y"]) ?? 0,
               width: abs(number(element["width"]) ?? 0), height: abs(number(element["height"]) ?? 0))
    }

    private static func number(_ value: Any?) -> CGFloat? {
        switch value {
        case let v as Double: v.isFinite ? CGFloat(v) : nil
        case let v as Int: CGFloat(v)
        case let v as NSNumber: CGFloat(truncating: v)
        default: nil
        }
    }

    // MARK: Export

    /// An Excalidraw scene of `nodes` (as linked cards, with arrows to their parents if those are
    /// included), `annotations` and the groups containing them (as frames).
    /// - Parameter clipboard: the format excalidraw.com accepts on paste, instead of a file.
    public static func export(nodes: [BrowserNode], annotations: [Annotation], groups: [TabGroup] = [],
                              treeColors: [UUID: String] = [:], clipboard: Bool = false) throws -> Data {
        var elements: [[String: Any]] = []
        let now = Int(Date().timeIntervalSince1970 * 1000)
        var counter = 0
        func base(_ id: String, _ type: String, _ r: CGRect, seed: UInt64) -> [String: Any] {
            counter += 1
            return [
                "id": id, "type": type, "x": r.minX, "y": r.minY, "width": r.width, "height": r.height, "angle": 0,
                "strokeColor": defaultInk, "backgroundColor": "transparent", "fillStyle": "solid", "strokeWidth": 2,
                "strokeStyle": "solid", "roughness": 1, "opacity": 100, "groupIds": [String](), "frameId": NSNull(),
                "roundness": NSNull(), "seed": Int(seed % 2_147_483_647), "version": 1, "versionNonce": counter,
                "isDeleted": false, "boundElements": NSNull(), "updated": now, "link": NSNull(), "locked": false,
            ]
        }
        func textElement(_ id: String, _ text: String, in r: CGRect, size: CGFloat, family: Int, color: String, container: String?) -> [String: Any] {
            let lines = max(1, text.split(separator: "\n", omittingEmptySubsequences: false).count)
            let height = size * 1.25 * CGFloat(lines)
            let width = container == nil ? r.width : max(10, r.width - 20)
            let frame = container == nil ? r : CGRect(x: r.midX - width / 2, y: r.midY - height / 2, width: width, height: height)
            var e = base(id, "text", frame, seed: UInt64(abs(id.hashValue)))
            e["strokeColor"] = color
            e["text"] = text
            e["originalText"] = text
            e["fontSize"] = size
            e["fontFamily"] = family
            e["textAlign"] = container == nil ? "left" : "center"
            e["verticalAlign"] = container == nil ? "top" : "middle"
            e["containerId"] = container ?? NSNull()
            e["lineHeight"] = 1.25
            e["autoResize"] = true
            return e
        }

        // Frames for the outermost groups; nested groups become Excalidraw groups (selected together).
        let groupIndex = GroupIndex(CanvasDocument(nodes: nodes, annotations: annotations, groups: groups))
        let included = Set(nodes.map(\.id)).union(annotations.map(\.id))
        var frameOf: [UUID: String] = [:], innerGroupsOf: [UUID: [String]] = [:]
        for id in included {
            let ancestors = groupIndex.ancestors(of: id)
            if let outer = ancestors.last { frameOf[id] = outer.uuidString }
            innerGroupsOf[id] = ancestors.dropLast().map(\.uuidString)
        }
        var frameRects: [UUID: CGRect] = [:]
        let frames = Dictionary(nodes.map { ($0.id, $0.frame) } + annotations.map { ($0.id, $0.bounds) }, uniquingKeysWith: { a, _ in a })
        for id in groupIndex.ordered where groupIndex.depth(of: id) == 0 {
            if let r = groupIndex.bounds(of: id, padding: 40, frame: { frames[$0] }) { frameRects[id] = r }
        }
        for (id, r) in frameRects {
            var e = base(id.uuidString, "frame", r, seed: 1)
            e["name"] = groupIndex.byID[id]?.title ?? "Frame"
            e["roughness"] = 0
            e["strokeWidth"] = 2
            elements.append(e)
        }
        func place(_ e: inout [String: Any], _ id: UUID) {
            if let frame = frameOf[id] { e["frameId"] = frame }
            e["groupIds"] = innerGroupsOf[id] ?? []
        }

        // Tabs as cards with their title, linked to the page.
        let tabIDs = Set(nodes.map(\.id))
        var arrowsOf: [UUID: [String]] = [:]
        var arrows: [[String: Any]] = []
        for node in nodes {
            guard let parent = node.parentID, tabIDs.contains(parent), let parentNode = nodes.first(where: { $0.id == parent }) else { continue }
            let arrowID = "edge-\(node.id.uuidString)"
            let (fromSide, toSide) = EdgeRouter.sides(from: parentNode.frame, to: node.frame)
            let a = fromSide.midpoint(of: parentNode.frame), b = toSide.midpoint(of: node.frame)
            var e = base(arrowID, "arrow", CGRect(corner: a, b), seed: 7)
            e["x"] = a.x
            e["y"] = a.y
            e["points"] = [[0, 0], [b.x - a.x, b.y - a.y]]
            e["strokeColor"] = treeColors[node.id] ?? defaultInk
            e["roundness"] = ["type": 2]
            e["startArrowhead"] = NSNull()
            e["endArrowhead"] = "arrow"
            e["startBinding"] = ["elementId": parent.uuidString, "focus": 0, "gap": 6]
            e["endBinding"] = ["elementId": node.id.uuidString, "focus": 0, "gap": 6]
            e["customData"] = ["infinityBrowser": ["kind": "edge"]]
            arrowsOf[parent, default: []].append(arrowID)
            arrowsOf[node.id, default: []].append(arrowID)
            arrows.append(e)
        }
        for node in nodes {
            let id = node.id.uuidString, textID = "label-\(id)"
            var e = base(id, "rectangle", node.frame, seed: UInt64(abs(id.hashValue)))
            let color = node.color ?? treeColors[node.id]
            e["strokeColor"] = color ?? defaultInk
            e["backgroundColor"] = "#f8f9fa"
            e["roundness"] = ["type": 3]
            e["link"] = node.url.isEmpty ? NSNull() : node.url
            var bound: [[String: String]] = [["type": "text", "id": textID]]
            bound += (arrowsOf[node.id] ?? []).map { ["type": "arrow", "id": $0] }
            e["boundElements"] = bound
            var custom: [String: Any] = ["kind": "tab", "id": id, "url": node.url, "title": node.title]
            if let parent = node.parentID { custom["parent"] = parent.uuidString }
            if let label = node.label { custom["label"] = label }
            if let color = node.color { custom["color"] = color }
            e["customData"] = ["infinityBrowser": custom]
            place(&e, node.id)
            elements.append(e)
            var caption = node.displayTitle
            if let label = node.label, !label.isEmpty { caption = "\(label)\n\(caption)" }
            if let host = URL(string: node.url)?.host(), host != caption { caption += "\n\(host)" }
            var text = textElement(textID, caption, in: node.frame, size: 28, family: 2, color: defaultInk, container: id)
            place(&text, node.id)
            elements.append(text)
        }
        elements += arrows

        // Drawings.
        for a in annotations {
            let id = a.id.uuidString
            let style = a.renderStyle
            let type: String = switch a.kind {
            case .rectangle: "rectangle"
            case .ellipse: "ellipse"
            case .diamond: "diamond"
            case .line: "line"
            case .arrow: "arrow"
            case .freehand: "freedraw"
            case .text: "text"
            }
            let stroke = style.strokeColor == "ink" ? defaultInk : style.strokeColor
            var e: [String: Any]
            if a.kind == .text {
                e = textElement(id, a.text, in: a.rect, size: style.fontSize, family: family(style.fontFamily), color: stroke, container: nil)
            } else {
                e = base(id, type, a.bounds, seed: a.seed)
                e["strokeColor"] = stroke
                if let fill = style.fillColor { e["backgroundColor"] = fill == "ink" ? defaultInk : fill }
                e["fillStyle"] = switch style.fillStyle {
                case .hachure: "hachure"
                case .crossHatch: "cross-hatch"
                case .solid: "solid"
                }
                e["strokeWidth"] = style.strokeWidth
                e["strokeStyle"] = style.dash.rawValue
                e["roughness"] = style.sloppiness
                if a.kind.isLinear {
                    let origin = a.points[0]
                    e["x"] = origin.x
                    e["y"] = origin.y
                    e["points"] = a.points.map { [$0.x - origin.x, $0.y - origin.y] }
                    if a.kind == .freehand {
                        e["pressures"] = [Double]()
                        e["simulatePressure"] = true
                    } else {
                        e["startArrowhead"] = NSNull()
                        e["endArrowhead"] = a.kind == .arrow ? "arrow" : NSNull()
                        e["roundness"] = ["type": 2]
                    }
                } else if a.kind == .rectangle || a.kind == .diamond {
                    e["roundness"] = ["type": 3]
                }
                if !a.text.isEmpty, a.kind.isShape {
                    let textID = "label-\(id)"
                    e["boundElements"] = [["type": "text", "id": textID]]
                    var text = textElement(textID, a.text, in: a.rect, size: style.fontSize, family: family(style.fontFamily),
                                           color: stroke, container: id)
                    place(&text, a.id)
                    place(&e, a.id)
                    e["opacity"] = Int((style.opacity * 100).rounded())
                    elements.append(e)
                    elements.append(text)
                    continue
                }
            }
            e["opacity"] = Int((style.opacity * 100).rounded())
            place(&e, a.id)
            elements.append(e)
        }

        var root: [String: Any] = ["type": clipboard ? clipboardType : fileType, "elements": elements, "files": [String: Any]()]
        if !clipboard {
            root["version"] = 2
            root["source"] = "https://github.com/thomascamminady/infinitybrowser"
            root["appState"] = ["viewBackgroundColor": "#ffffff", "gridSize": NSNull()]
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func family(_ family: FontFamily) -> Int {
        switch family {
        case .hand: 5 // Excalifont
        case .normal: 2
        case .code: 3
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

extension CGPoint {
    func rotated(by angle: CGFloat, around center: CGPoint) -> CGPoint {
        let dx = x - center.x, dy = y - center.y
        return CGPoint(x: center.x + dx * cos(angle) - dy * sin(angle), y: center.y + dx * sin(angle) + dy * cos(angle))
    }
}
