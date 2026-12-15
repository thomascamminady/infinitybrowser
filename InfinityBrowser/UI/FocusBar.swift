import CanvasCore
import SwiftUI

/// The bar above a page in focus mode, in the window's title bar (below the canvas bar when there
/// is one). It shows where the page is: the canvas (back to it), the canvas's trees as colored
/// chips, and, opened up inside the current tree's chip, the tab's place in it: its parents, the
/// tab, then its children. Like a browser's tab groups, one level down from the canvas bar.
struct FocusBar: View {
    @Bindable var store: CanvasStore

    private let maxChildren = 12

    var body: some View {
        HStack(spacing: 6) {
            Button {
                store.exitFocusMode()
            } label: {
                // Without a canvas bar, this is where the canvas's name shows.
                Label(store.showsCanvasBar ? "Canvas" : store.displayName, systemImage: "infinity")
                    .lineLimit(1)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .frame(maxWidth: 200)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .fixedSize(horizontal: true, vertical: false)
            .help("Show the canvas (\(shortcut("toggleFocusMode")), pinch in, or double-click the tab)")

            if store.config.focusMode.showTreeBar, let path = store.focusPath {
                Divider().frame(height: 14)
                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            let current = store.treeRoot(of: path.current.id)
                            ForEach(store.trees) { tree in
                                if tree.id == current {
                                    currentTree(tree, path: path).id(tree.id)
                                } else {
                                    TreeChip(store: store, tree: tree, isCurrent: false).id(tree.id)
                                }
                            }
                        }
                        .animation(.snappy(duration: 0.2), value: path.children.map(\.id))
                        .animation(.snappy(duration: 0.2), value: current(path))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // To the tab you're on, not its tree: an open tree can be wider than the bar.
                    .onChange(of: path.current.id) { _, id in
                        withAnimation(.snappy(duration: 0.2)) { scroller.scrollTo(Self.chipID(id), anchor: .center) }
                    }
                    .onAppear { scroller.scrollTo(Self.chipID(path.current.id), anchor: .center) }
                }
            }

            Spacer(minLength: 8)

            Button {
                store.newChildTab(of: store.focusModeTabID)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("New child tab (\(shortcut("newChildTab")))")
            .accessibilityLabel("New child tab")
        }
        // Below the canvas bar there are no traffic lights to make room for.
        .padding(.leading, store.showsCanvasBar ? 12 : store.focusBarLeadingInset)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity)
        .frame(height: store.focusBarHeight)
        .background {
            Color(nsColor: .windowBackgroundColor)
                .gesture(WindowDragGesture())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus mode")
    }

    private func current(_ path: (ancestors: [BrowserNode], current: BrowserNode, children: [BrowserNode])) -> UUID? {
        store.treeRoot(of: path.current.id)
    }

    private func treeColor(_ hex: String?) -> Color { Color(nsColor: Theme.swatch(hex)) }

    /// A tab chip's scroll id, apart from its tree's (a tree's first tab has the tree's id).
    static func chipID(_ id: UUID) -> String { "tab-" + id.uuidString }

    /// The tree the page is in, opened up: its first tab, the page's parents, the page, and its children.
    private func currentTree(_ tree: TreeSummary, path: (ancestors: [BrowserNode], current: BrowserNode, children: [BrowserNode])) -> some View {
        let isRoot = path.current.id == tree.id
        return HStack(spacing: 2) {
            if let root = isRoot ? path.current : path.ancestors.first {
                chip(root, isCurrent: isRoot, dot: treeColor(tree.color))
            }
            if !isRoot {
                ForEach(path.ancestors.dropFirst()) { node in
                    separator
                    chip(node, isCurrent: false)
                }
                separator
                chip(path.current, isCurrent: true)
            }
            if !path.children.isEmpty {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 6)
                    .accessibilityLabel("Child tabs")
                ForEach(path.children.prefix(maxChildren)) { chip($0, isCurrent: false) }
                if path.children.count > maxChildren {
                    Text("+\(path.children.count - maxChildren)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 26)
        .background(Capsule().fill(treeColor(tree.color).opacity(0.16)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tree \(tree.name)")
    }

    private var separator: some View {
        Image(systemName: "chevron.compact.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func chip(_ node: BrowserNode, isCurrent: Bool, dot: Color? = nil) -> some View {
        let highlighted = store.focusBarHighlight == node.id
        return Button {
            if !isCurrent { store.switchFocusMode(to: node.id) }
        } label: {
            HStack(spacing: 5) {
                if node.isUnread { UnreadDot() }
                // Inside a tree only its first tab carries the tree's color; a tab colored on its own keeps its dot.
                if let color = dot ?? node.color.map({ treeColor($0) }) {
                    Circle().fill(color).frame(width: 7, height: 7)
                }
                Text(node.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .frame(maxWidth: isCurrent ? 280 : 180)
            .background(Capsule().fill(isCurrent ? Color(nsColor: .windowBackgroundColor).opacity(0.9)
                    : highlighted ? Color.accentColor.opacity(0.28) : Color.clear))
            .shadow(color: .black.opacity(isCurrent ? 0.12 : 0), radius: 1, y: 0.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .draggable(TabsDrag.payload(canvas: store.canvasID, tab: node.id))
        .contextMenu {
            MoveToCanvasMenu(store: store, title: dot != nil ? "Move Tree to Canvas" : "Move to Canvas", tab: node.id)
        }
        .help(node.url)
        .id(Self.chipID(node.id))
        .accessibilityLabel(isCurrent ? "\(node.displayName), current tab" : node.isUnread ? "\(node.displayName), unread" : node.displayName)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func shortcut(_ name: String) -> String {
        store.keyBindings.menu[name]?.description ?? "no shortcut"
    }
}

/// A tree: a dot in its color, its name and how many tabs it has. Clicking it goes back to where
/// you were in it; drag it onto a canvas tab to move it there. In the focus bar and the tree bar.
struct TreeChip: View {
    let store: CanvasStore
    let tree: TreeSummary
    /// The tree you're in, on the canvas.
    let isCurrent: Bool

    private var color: Color { Color(nsColor: Theme.swatch(tree.color)) }

    var body: some View {
        Button {
            store.showTree(tree.id)
        } label: {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(tree.name).lineLimit(1).truncationMode(.tail)
                if tree.tabCount > 1 {
                    Text("\(tree.tabCount)").foregroundStyle(.tertiary).monospacedDigit()
                }
                if tree.unreadCount > 0 { UnreadCount(count: tree.unreadCount) }
            }
            .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .frame(maxWidth: 160)
            .background {
                if isCurrent {
                    Capsule().fill(color.opacity(0.18))
                } else {
                    Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .draggable(TabsDrag.payload(canvas: store.canvasID, tab: tree.id))
        .contextMenu {
            Button("Show Tree") { store.showTree(tree.id) }
            Button("Zoom to Tree") { store.zoomToTree(tree.id) }
            Button("Mark All as Read") { store.markTreeRead(tree.id) }
                .disabled(tree.unreadCount == 0)
            MoveToCanvasMenu(store: store, title: "Move Tree to Canvas", tab: tree.id)
            Divider()
            Button(tree.tabCount == 1 ? "Close Tab" : "Close Tree (\(tree.tabCount) Tabs)") {
                store.closeNodes([tree.id], includingDescendants: true)
            }
        }
        .help(help)
        .accessibilityLabel((isCurrent ? "\(tree.name), current tree with \(tree.tabCount) tabs" : "\(tree.name), tree with \(tree.tabCount) tabs")
            + (tree.unreadCount > 0 ? ", \(tree.unreadCount) unread" : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

extension TreeChip {
    private var help: String {
        let unread = tree.unreadCount == 0 ? "" : tree.unreadCount == 1 ? ", 1 unread" : ", \(tree.unreadCount) unread"
        return tree.tabCount == 1 ? "\(tree.name)\(unread) — drag onto a canvas tab to move it"
            : "\(tree.name) — \(tree.tabCount) tabs\(unread). Drag onto a canvas tab to move the tree."
    }
}

/// A tab opened in the background and not looked at yet, as in Mail.
struct UnreadDot: View {
    var body: some View {
        Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityHidden(true)
    }
}

/// How many tabs of a tree are unread.
struct UnreadCount: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 16, minHeight: 15)
            .background(Capsule().fill(Color.accentColor))
            .accessibilityHidden(true)
    }
}

/// A tab and its children to another canvas: the same choices as on the canvas.
struct MoveToCanvasMenu: View {
    let store: CanvasStore
    let title: String
    let tab: UUID

    var body: some View {
        Menu(title) {
            Button("New Canvas") { store.moveTabs([tab], to: .newCanvas) }
            Button("New Private Canvas") { store.moveTabs([tab], to: .newPrivateCanvas) }
            let others = (store.browser?.openCanvases ?? []).filter { $0.id != store.canvasID }
            if !others.isEmpty { Divider() }
            ForEach(others, id: \.id) { canvas in
                Button(canvas.name) { store.moveTabs([tab], to: .canvas(canvas.id)) }
            }
        }
    }
}
