import AppKit
import CanvasCore
import SwiftUI

/// The canvases of a window, as tabs in the title bar row beside the traffic lights, like a
/// browser's tab bar one level up: each canvas is a group of tabs. Click to switch, double-click
/// to rename, drag to reorder or into another window's bar, × to close. Tabs dragged up from the
/// canvas drop onto a canvas tab (or + for a new canvas) to move there with the tabs below them.
struct CanvasBar: View {
    let browser: Browser
    @Bindable var window: BrowserWindow
    /// The canvas in front, for the title bar's measurements.
    let store: CanvasStore

    var body: some View {
        HStack(spacing: 4) {
            ForEach(window.canvasIDs, id: \.self) { id in
                CanvasTab(browser: browser, window: window, id: id)
                    .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
            }
            NewCanvasButton(browser: browser, window: window)
            Spacer(minLength: 24)
        }
        .animation(.snappy(duration: 0.2), value: window.canvasIDs)
        .padding(.leading, store.focusBarLeadingInset)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity)
        .frame(height: store.focusBarHeight)
        .background {
            TitleBarArea()
                .background(Color(nsColor: .windowBackgroundColor))
                .overlay(alignment: .bottom) { Divider() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvases")
    }
}

private struct CanvasTab: View {
    let browser: Browser
    @Bindable var window: BrowserWindow
    let id: String
    @State private var hovering = false
    @State private var draft = ""
    /// A canvas tab, or a tree or tab from the focus bar, is being dragged over this one.
    @State private var canvasDragOver = false
    @FocusState private var editing: Bool

    private var isSelected: Bool { window.selectedID == id }
    private var isPrivate: Bool { Browser.isPrivateCanvas(id) }
    private var isDropTarget: Bool { window.dropTarget == .canvas(id) || window.receivedID == id }

    var body: some View {
        HStack(spacing: 5) {
            if isPrivate {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.indigo)
                    .accessibilityLabel("Private")
            }
            if window.renamingID == id {
                TextField("Canvas Name", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($editing)
                    .onSubmit(commitRename)
                    .onExitCommand { window.renamingID = nil }
                    .onChange(of: editing) { _, focused in if !focused { commitRename() } }
                    .onAppear {
                        draft = browser.canvasName(id)
                        editing = true
                    }
            } else {
                Text(browser.canvasName(id))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            closeButton
        }
        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
        .foregroundStyle(isSelected ? .primary : .secondary)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minWidth: 72, maxWidth: 220)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 7).fill(fill))
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .overlay {
            if canvasDragOver {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { window.renamingID = id }
        .simultaneousGesture(TapGesture().onEnded { browser.select(id, in: window) })
        .contextMenu { menu }
        .draggable(CanvasTabDrag.prefix + id)
        .dropDestination(for: String.self) { items, location in
            canvasDragOver = false
            // A tree or tab from the focus bar moves here, with its children.
            if let tabs = items.first.flatMap(TabsDrag.parse) {
                guard tabs.canvas != id else { return false }
                browser.store(for: tabs.canvas).moveTabs([tabs.tab], to: .canvas(id))
                return true
            }
            guard let dragged = items.first.flatMap(CanvasTabDrag.canvasID) else { return false }
            let width = window.tabFrames[id]?.width ?? 0
            let index = window.canvasIDs.firstIndex(of: id) ?? 0
            let before = location.x < width / 2 ? id : window.canvasIDs.dropFirst(index + 1).first
            browser.moveCanvas(dragged, to: window, before: before)
            canvasDragOver = false
            return true
        } isTargeted: { targeted in
            canvasDragOver = targeted
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { window.tabFrames[id] = $0 }
        .help(tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isPrivate ? "\(browser.canvasName(id)), private canvas" : browser.canvasName(id))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .animation(.snappy(duration: 0.15), value: isDropTarget)
    }

    private var fill: Color {
        if isDropTarget { return Color.accentColor.opacity(0.25) }
        if isPrivate { return Color.indigo.opacity(isSelected ? 0.28 : hovering ? 0.18 : 0.1) }
        return Color.primary.opacity(isSelected ? 0.1 : hovering ? 0.05 : 0)
    }

    /// The × shows on the canvas in front and under the pointer, keeping the others calm.
    private var closeButton: some View {
        Button {
            browser.closeCanvas(id)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(hovering || isSelected ? 1 : 0)
        .help("Close Canvas")
        .accessibilityLabel("Close canvas")
    }

    @ViewBuilder private var menu: some View {
        Button("Rename Canvas…") { window.renamingID = id }
        Button("Move to New Window") { browser.moveCanvasToNewWindow(id) }
            .disabled(window.canvasIDs.count < 2)
        Divider()
        Button("Close Canvas") { browser.closeCanvas(id) }
        Button("Close Other Canvases") { browser.closeOtherCanvases(than: id) }
            .disabled(window.canvasIDs.count < 2)
    }

    private var tooltip: String {
        let name = browser.canvasName(id)
        let count = browser.library.entry(id)?.tabCount
        let tabs = count.map { $0 == 1 ? " — 1 tab" : " — \($0) tabs" } ?? ""
        return isPrivate ? "\(name) (private: gone when closed)" : name + tabs
    }

    private func commitRename() {
        guard window.renamingID == id else { return }
        window.renamingID = nil
        browser.store(for: id).renameCanvas(draft)
    }
}

/// The + at the end of the bar: a click makes a new canvas, holding it offers a private one.
private struct NewCanvasButton: View {
    let browser: Browser
    @Bindable var window: BrowserWindow

    var body: some View {
        Menu {
            Button("New Canvas") { browser.newCanvas() }
            Button("New Private Canvas") { browser.newCanvas(isPrivate: true) }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
        } primaryAction: {
            browser.newCanvas()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 26, height: 24)
        .background(RoundedRectangle(cornerRadius: 7).fill(window.dropTarget == .newCanvas ? Color.accentColor.opacity(0.25) : .clear))
        .overlay {
            if window.dropTarget == .newCanvas {
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            window.dropTarget = nil
            guard let tabs = items.first.flatMap(TabsDrag.parse) else { return false }
            browser.store(for: tabs.canvas).moveTabs([tabs.tab], to: .newCanvas)
            return true
        } isTargeted: { targeted in
            if targeted { window.dropTarget = .newCanvas } else if window.dropTarget == .newCanvas { window.dropTarget = nil }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { window.newCanvasButtonFrame = $0 }
        .help("New Canvas — hold for a private one. Drop tabs here to move them to a new canvas.")
        .accessibilityLabel("New canvas")
    }
}

/// A canvas tab being dragged, as text: only drops that carry the prefix are canvas tabs.
enum CanvasTabDrag {
    static let prefix = "infinitybrowser-canvas:"

    static func canvasID(_ text: String) -> String? {
        text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : nil
    }
}

/// A tree or a tab (with its children) dragged out of the focus bar, as text: the canvas it is
/// on and its first tab.
enum TabsDrag {
    static let prefix = "infinitybrowser-tabs:"

    static func payload(canvas: String, tab: UUID) -> String { prefix + canvas + "/" + tab.uuidString }

    static func parse(_ text: String) -> (canvas: String, tab: UUID)? {
        guard text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        guard let slash = rest.lastIndex(of: "/"), let tab = UUID(uuidString: String(rest[rest.index(after: slash)...])),
              slash > rest.startIndex else { return nil }
        return (String(rest[..<slash]), tab)
    }
}

/// The empty part of a bar in the title bar row behaves like a title bar: drag to move the
/// window, double-click to zoom it (or whatever the system setting says).
struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarAreaView { TitleBarAreaView() }
    func updateNSView(_ nsView: TitleBarAreaView, context: Context) {}
}

final class TitleBarAreaView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            TitleBarDoubleClick.current.perform(on: window)
        } else {
            window.performDrag(with: event)
        }
    }
}

/// Hands the window a SwiftUI view is in to `onWindow`, once it has one.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> AccessorView { AccessorView(onWindow: onWindow) }
    func updateNSView(_ nsView: AccessorView, context: Context) {}

    final class AccessorView: NSView {
        let onWindow: (NSWindow) -> Void

        init(onWindow: @escaping (NSWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
