import AppKit
import CanvasCore
import Observation

/// The single source of truth for the canvas: tabs, annotations, camera, selection and tools.
/// The AppKit `CanvasView` renders it; the SwiftUI chrome edits it.
@MainActor
@Observable
final class CanvasStore {
    var document: CanvasDocument
    var camera: Camera {
        didSet { canvas?.cameraDidChange(); scheduleSave() }
    }

    var selection: Set<UUID> = [] {
        didSet { if selection != oldValue { canvas?.selectionDidChange() } }
    }

    var tool: Tool = .select {
        didSet { canvas?.toolDidChange() }
    }

    var toolLocked = false
    /// Style applied to newly drawn annotations.
    var style = AnnotationStyle()
    var showGrid = true { didSet { canvas?.setNeedsRedraw() } }
    var snapToGrid = false
    var showMinimap = true
    var showingHelp = false
    var viewSize: CGSize = .zero
    /// The tab the user last interacted with; target of navigation commands.
    var activeNodeID: UUID?

    @ObservationIgnored weak var canvas: CanvasView?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored let storageURL: URL

    static let gridSize: CGFloat = 24

    init() {
        let folder = URL.applicationSupportDirectory.appending(path: "InfinityBrowser", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        storageURL = folder.appending(path: "canvas.json")

        if let data = try? Data(contentsOf: storageURL),
           let saved = try? JSONDecoder().decode(CanvasDocument.self, from: data) {
            document = saved
            camera = saved.camera
        } else {
            let welcome = Self.welcomeDocument()
            document = welcome
            camera = welcome.camera
        }
    }

    // MARK: Lookup

    func node(_ id: UUID) -> BrowserNode? { document.node(id) }
    func annotation(_ id: UUID) -> Annotation? { document.annotation(id) }

    var selectedNodeIDs: [UUID] { document.nodes.map(\.id).filter(selection.contains) }
    var selectedAnnotations: [Annotation] { document.annotations.filter { selection.contains($0.id) } }

    /// The tab that navigation commands (back, reload, …) act on.
    var targetNodeID: UUID? {
        if selectedNodeIDs.count == 1 { return selectedNodeIDs[0] }
        if let active = activeNodeID, node(active) != nil { return active }
        return nil
    }

    func bounds(of id: UUID) -> CGRect? {
        node(id)?.frame ?? annotation(id)?.bounds
    }

    // MARK: Undoable mutations

    private var undoManager: UndoManager? { canvas?.window?.undoManager }

    /// Applies `change` to the document as one undoable step.
    func perform(_ actionName: String, _ change: (inout CanvasDocument) -> Void) {
        let before = document
        change(&document)
        commit(actionName, from: before)
    }

    /// Registers an undo step for a change that was already applied (e.g. after a drag).
    func commit(_ actionName: String, from before: CanvasDocument) {
        guard before != document else { return }
        registerUndo(restoring: before, actionName: actionName)
        documentDidChange()
    }

    private func registerUndo(restoring snapshot: CanvasDocument, actionName: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let current = store.document
                store.document = snapshot
                store.registerUndo(restoring: current, actionName: actionName)
                store.selection = store.selection.filter { store.bounds(of: $0) != nil }
                store.documentDidChange()
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Call after any document change so the canvas re-syncs and the change is saved.
    func documentDidChange() {
        canvas?.syncNodes()
        scheduleSave()
    }

    // MARK: Tabs

    @discardableResult
    func addNode(url: String, parent: UUID? = nil, frame: CGRect? = nil, select: Bool = true) -> UUID {
        let size = BrowserNode.defaultSize
        let target: CGRect
        if let frame {
            target = frame
        } else if let parent, node(parent) != nil {
            target = document.frameForNewChild(of: parent, size: size)
        } else {
            let center = camera.worldCenter(viewSize: viewSize)
            let preferred = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
            target = document.freeFrame(near: preferred)
        }
        let node = BrowserNode(parentID: parent, frame: target, url: url)
        perform(parent == nil ? "New Tab" : "Open Link") { doc in
            if let parent, let index = doc.nodeIndex(parent) { doc.nodes[index].isCollapsed = false }
            doc.nodes.append(node)
        }
        if select {
            selection = [node.id]
            activeNodeID = node.id
        }
        return node.id
    }

    /// Creates an empty tab in the middle of the screen and focuses its address field.
    func newTab() {
        tool = .select
        let id = addNode(url: "")
        focusNode(id)
        canvas?.focusAddressField(of: id)
    }

    /// Opens `url` as a child of `parent`, e.g. for ⌘-clicked links.
    @discardableResult
    func openChild(of parent: UUID, url: String, reveal: Bool = false) -> UUID {
        let id = addNode(url: url, parent: parent, select: reveal)
        if reveal { revealNode(id) }
        return id
    }

    func closeNodes(_ ids: Set<UUID>, includingDescendants: Bool = false) {
        guard !ids.isEmpty else { return }
        var doomed = ids
        if includingDescendants {
            for id in ids { doomed.formUnion(document.descendants(of: id)) }
        }
        perform(doomed.count == 1 ? "Close Tab" : "Close Tabs") { $0.removeNodes(doomed) }
        selection.subtract(doomed)
        if let active = activeNodeID, doomed.contains(active) { activeNodeID = nil }
    }

    func toggleCollapsed(_ id: UUID) {
        guard document.hasChildren(id) else { return }
        perform("Collapse Tab") { doc in
            if let i = doc.nodeIndex(id) { doc.nodes[i].isCollapsed.toggle() }
        }
        selection.subtract(document.descendants(of: id))
    }

    func selectSubtree(of id: UUID) {
        selection = Set([id] + document.descendants(of: id).filter(document.isNodeVisible))
    }

    /// Live metadata coming from the web view. Not undoable.
    func updateNodeMetadata(_ id: UUID, url: String?, title: String?) {
        guard let i = document.nodeIndex(id) else { return }
        if let url, document.nodes[i].url != url { document.nodes[i].url = url }
        if let title, document.nodes[i].title != title { document.nodes[i].title = title }
        canvas?.setNeedsRedraw()
        scheduleSave()
    }

    // MARK: Annotations

    /// New drawings look the same on screen whatever the zoom: 2pt drawn at 50% becomes 4pt in the world.
    var newAnnotationScale: CGFloat { clamp(1 / camera.zoom, 0.25, 12) }

    func addAnnotation(_ annotation: Annotation, select: Bool = true) {
        perform("Add \(annotation.kind.rawValue.capitalized)") { $0.annotations.append(annotation) }
        if select { selection = [annotation.id] }
    }

    /// Changes the current style and applies the same change to every selected annotation.
    func updateStyle(_ change: (inout AnnotationStyle) -> Void) {
        change(&style)
        let ids = Set(selectedAnnotations.map(\.id))
        guard !ids.isEmpty else { return }
        perform("Change Style") { doc in
            for i in doc.annotations.indices where ids.contains(doc.annotations[i].id) {
                change(&doc.annotations[i].style)
                if doc.annotations[i].kind == .text { doc.annotations[i].rect.size = TextMetrics.size(of: doc.annotations[i]) }
            }
        }
    }

    func setLayer(_ layer: AnnotationLayer) {
        let ids = Set(selectedAnnotations.map(\.id))
        guard !ids.isEmpty else { return }
        perform(layer == .front ? "Bring to Front" : "Send to Back") { doc in
            let moved = doc.annotations.filter { ids.contains($0.id) }.map { var a = $0; a.layer = layer; return a }
            doc.annotations.removeAll { ids.contains($0.id) }
            if layer == .front { doc.annotations.append(contentsOf: moved) } else { doc.annotations.insert(contentsOf: moved, at: 0) }
        }
    }

    // MARK: Selection-wide commands

    func selectAll() {
        selection = document.visibleNodeIDs.union(document.annotations.map(\.id))
    }

    func deleteSelection() {
        let nodeIDs = Set(selectedNodeIDs)
        let annotationIDs = Set(selectedAnnotations.map(\.id))
        guard !nodeIDs.isEmpty || !annotationIDs.isEmpty else { return }
        perform("Delete") { doc in
            doc.removeNodes(nodeIDs)
            doc.annotations.removeAll { annotationIDs.contains($0.id) }
        }
        selection = []
    }

    func duplicateSelection() {
        let offset = CGPoint(x: 32, y: 32)
        var newIDs: Set<UUID> = []
        perform("Duplicate") { doc in
            for annotation in doc.annotations where selection.contains(annotation.id) {
                var copy = annotation
                copy.id = UUID()
                copy.seed = UInt64.random(in: 1 ... UInt64.max)
                copy.translate(by: offset)
                doc.annotations.append(copy)
                newIDs.insert(copy.id)
            }
            for node in doc.nodes where selection.contains(node.id) {
                let copy = BrowserNode(parentID: node.parentID, frame: node.frame.translated(by: CGPoint(x: 0, y: node.frame.height + 60)),
                                       url: node.url, title: node.title)
                doc.nodes.append(copy)
                newIDs.insert(copy.id)
            }
        }
        if !newIDs.isEmpty { selection = newIDs }
    }

    func translate(_ ids: Set<UUID>, by delta: CGPoint, in doc: inout CanvasDocument) {
        var movedNodes = ids
        // Hidden descendants of collapsed tabs travel with them.
        for id in ids where doc.node(id)?.isCollapsed == true { movedNodes.formUnion(doc.descendants(of: id)) }
        for i in doc.nodes.indices where movedNodes.contains(doc.nodes[i].id) {
            doc.nodes[i].frame = doc.nodes[i].frame.translated(by: delta)
        }
        for i in doc.annotations.indices where ids.contains(doc.annotations[i].id) {
            doc.annotations[i].translate(by: delta)
        }
    }

    func nudgeSelection(by delta: CGPoint) {
        guard !selection.isEmpty else { return }
        perform("Move") { translate(selection, by: delta, in: &$0) }
    }

    // MARK: Persistence

    /// Coalesces saves: at most one pending write, ~1 s after the first change.
    func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self else { return }
            self.saveTask = nil
            self.saveNow()
        }
    }

    func saveNow() {
        var doc = document
        doc.camera = camera
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(doc).write(to: storageURL, options: .atomic)
        } catch {
            NSLog("InfinityBrowser: failed to save canvas: \(error)")
        }
    }

    func exportDocument() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Canvas.infinitycanvas.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var doc = document
        doc.camera = camera
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(doc).write(to: url, options: .atomic)
    }

    func importDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url),
              let imported = try? JSONDecoder().decode(CanvasDocument.self, from: data) else { return }
        perform("Import Canvas") { $0 = imported }
        selection = []
        canvas?.animateCamera(to: imported.camera)
    }

    func clearCanvas() {
        perform("Clear Canvas") { doc in
            doc.nodes.removeAll()
            doc.annotations.removeAll()
        }
        selection = []
    }

    static func welcomeDocument() -> CanvasDocument {
        var doc = CanvasDocument()
        let start = BrowserNode(frame: CGRect(x: 0, y: 0, width: 1024, height: 720), url: "https://en.wikipedia.org/wiki/Tree_(graph_theory)")
        doc.nodes = [start]
        var note = Annotation(kind: .text, rect: CGRect(x: 0, y: -150, width: 10, height: 10),
                              text: "Welcome! ⌘-click a link to open it as a child tab.\nPress ⌘T for a new tab, R / O / A / P / T to draw.",
                              style: AnnotationStyle(fontSize: 26))
        note.rect.size = TextMetrics.size(of: note)
        doc.annotations = [note]
        doc.camera = Camera(origin: CGPoint(x: -120, y: -220), zoom: 0.7)
        return doc
    }
}
