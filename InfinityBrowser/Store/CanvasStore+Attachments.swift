import AppKit
import CanvasCore

// MARK: - Drawings that belong to tabs
//
// The rules live in CanvasCore (Attachments.swift). Here: every change follows tabs (in
// `perform`), drawings are linked when drawn, moved or resized, and they hide with their tab.

extension CanvasStore {
    var attachesDrawings: Bool { config.drawing.attachToTabs }

    /// Whether a drawing is on show: not while the tab it belongs to is folded away.
    func isShown(_ annotation: Annotation) -> Bool {
        guard attachesDrawings, annotation.tabID != nil else { return true }
        let visible = structure.visibleIDs
        return annotation.tabIDs.allSatisfy(visible.contains)
    }

    /// Links drawings that were just drawn, moved or resized to the tab they are on or beside.
    func attachDrawings(_ ids: Set<UUID>, in doc: inout CanvasDocument) {
        guard attachesDrawings else { return }
        doc.attachDrawings(ids, distance: config.drawing.attachDistance)
    }

    /// The same, on the document as it is (inside a change that is committed afterwards).
    func attachDrawings(_ ids: Set<UUID>) {
        var doc = document
        attachDrawings(ids, in: &doc)
        if doc != document { document = doc }
    }

    /// The tabs these drawings would belong to where they are now, to show while one is dragged or drawn.
    func tabsForDrawings(_ drawings: [Annotation], in doc: CanvasDocument? = nil) -> Set<UUID> {
        guard attachesDrawings else { return [] }
        let doc = doc ?? document
        let visible = structure.visibleIDs
        var tabs = Set<UUID>()
        for drawing in drawings where !drawing.staysOnCanvas {
            let found = doc.tabsForDrawing(drawing, visible: visible, distance: config.drawing.attachDistance)
            if let tab = found.tab { tabs.insert(tab) }
            if let end = found.endTab { tabs.insert(end) }
        }
        return tabs
    }

    /// Right-click a drawing ▸ Detach from Tab (it stays where it is from now on) or Attach to Nearby Tab.
    func setSelectedDrawingsStayOnCanvas(_ stay: Bool) {
        let ids = Set(selectedAnnotations.map(\.id))
        guard !ids.isEmpty else { return }
        perform(stay ? "Detach from Tab" : "Attach to Tab") { doc in
            for i in doc.annotations.indices where ids.contains(doc.annotations[i].id) {
                doc.annotations[i].staysOnCanvas = stay
            }
            doc.attachDrawings(ids, distance: config.drawing.attachDistance)
        }
    }

    /// The selected tabs' own drawings, which go along when they are copied or duplicated.
    func drawingsBelonging(to tabs: Set<UUID>) -> [Annotation] {
        guard attachesDrawings, !tabs.isEmpty else { return [] }
        return document.annotations.filter { !$0.tabIDs.isEmpty && $0.tabIDs.allSatisfy(tabs.contains) }
    }
}
