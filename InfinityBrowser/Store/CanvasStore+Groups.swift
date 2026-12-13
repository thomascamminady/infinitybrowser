import AppKit
import CanvasCore

/// Where every group is drawn, computed once per change.
struct GroupLayout {
    var groups: [UUID: TabGroup] = [:]
    /// World rects of the groups that have visible content.
    var rects: [UUID: CGRect] = [:]
    /// Outermost first, so nested groups draw on top.
    var ordered: [UUID] = []
    var depth: [UUID: Int] = [:]
}

extension CanvasStore {
    var groupIndex: GroupIndex {
        if let cached = groupIndexCache { return cached }
        let built = GroupIndex(document)
        groupIndexCache = built
        return built
    }

    /// Group rectangles for drawing and hit testing. Follows tabs while they animate.
    var groupLayout: GroupLayout {
        guard !document.groups.isEmpty else { return GroupLayout() }
        let animating = canvas?.hasDisplayOverrides ?? false
        if !animating, let cached = groupLayoutCache, cached.revision == revision { return cached.layout }
        let index = groupIndex
        let visible = structure.visibleIDs
        var frames: [UUID: CGRect] = [:]
        for node in document.nodes where visible.contains(node.id) { frames[node.id] = canvas?.displayFrame(node) ?? node.frame }
        for annotation in document.annotations { frames[annotation.id] = annotation.bounds }
        var layout = GroupLayout(groups: index.byID, ordered: index.ordered)
        let padding = config.groups.padding
        for id in index.ordered {
            layout.depth[id] = index.depth(of: id)
            if let rect = index.bounds(of: id, padding: padding, frame: { frames[$0] }) { layout.rects[id] = rect }
        }
        groupLayoutCache = (revision, layout)
        return layout
    }

    var selectedGroupIDs: [UUID] { document.groups.map(\.id).filter(selection.contains) }

    /// The selection with every selected group replaced by what is inside it (for moving).
    var expandedSelection: Set<UUID> {
        var ids = selection
        for id in selection where groupIndex.byID[id] != nil { ids.formUnion(groupIndex.contents(of: id)) }
        return ids
    }

    /// The color a new group gets: the next palette color, none, or the configured one.
    private var nextGroupColor: String? {
        switch config.groups.defaultColor {
        case "none": return nil
        case "auto":
            let palette = config.edges.treePalette
            return palette.isEmpty ? nil : palette[document.groups.count % palette.count]
        default: return config.groups.defaultColor
        }
    }

    /// ⌘G: puts the selected tabs, drawings and groups in a new group (nested if they share one).
    func groupSelection() {
        let ids = document.nodes.map(\.id).filter(selection.contains)
            + document.annotations.map(\.id).filter(selection.contains)
            + selectedGroupIDs
        guard !ids.isEmpty else { NSSound.beep(); return }
        var created: UUID?
        let title = config.groups.defaultTitle, color = nextGroupColor
        perform("Group") { created = $0.group(ids, title: title, color: color) }
        if let created { selection = [created] }
    }

    /// ⇧⌘G: dissolves selected groups, or takes selected tabs and drawings out of their groups.
    func ungroupSelection() {
        let groups = selectedGroupIDs
        if !groups.isEmpty {
            perform("Ungroup") { doc in groups.forEach { doc.ungroup($0) } }
            selection = []
            return
        }
        let members = selection.filter { groupIndex.parent[$0] != nil }
        guard !members.isEmpty else { NSSound.beep(); return }
        perform("Remove from Group") { $0.removeFromGroups(members) }
    }

    func addSelection(toGroup groupID: UUID) {
        let ids = Array(selection.subtracting([groupID]))
        guard !ids.isEmpty else { return }
        perform("Add to Group") { $0.add(ids, toGroup: groupID) }
    }

    func renameGroup(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        perform("Rename Group") { doc in
            if let g = doc.groups.firstIndex(where: { $0.id == id }) { doc.groups[g].title = trimmed }
        }
    }

    func setGroupColor(_ id: UUID, color: String?) {
        perform("Change Group Color") { doc in
            if let g = doc.groups.firstIndex(where: { $0.id == id }) { doc.groups[g].color = color }
        }
    }

    func selectGroupContents(_ id: UUID) {
        selection = Set(groupIndex.contents(of: id))
    }

    func closeTabs(inGroup id: UUID) {
        let tabs = Set(groupIndex.contents(of: id)).intersection(document.nodes.map(\.id))
        guard !tabs.isEmpty else { return }
        closeNodes(tabs)
    }

    /// Sets (or with an empty string clears) the label of tabs.
    func setLabel(_ ids: [UUID], to label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        perform(trimmed.isEmpty ? "Remove Label" : "Label Tab") { doc in
            for id in ids { if let i = doc.nodeIndex(id) { doc.nodes[i].label = trimmed.isEmpty ? nil : trimmed } }
        }
    }

    /// Asks for a tab label in a small sheet-like alert.
    func promptForLabel(_ ids: [UUID]) {
        guard let first = ids.first, let node = node(first) else { return }
        let alert = NSAlert()
        alert.messageText = ids.count == 1 ? "Label “\(node.displayTitle)”" : "Label \(ids.count) Tabs"
        alert.informativeText = "Shown next to the page title. Leave empty to remove the label."
        if let text = Self.prompt(alert, initial: node.label ?? "", placeholder: "e.g. Read later") { setLabel(ids, to: text) }
    }

    func promptForGroupTitle(_ id: UUID) {
        guard let group = groupIndex.byID[id] else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Group"
        if let text = Self.prompt(alert, initial: group.title, placeholder: config.groups.defaultTitle) { renameGroup(id, to: text) }
    }

    private static func prompt(_ alert: NSAlert, initial: String, placeholder: String) -> String? {
        let field = NSTextField(string: initial)
        field.placeholderString = placeholder
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}
