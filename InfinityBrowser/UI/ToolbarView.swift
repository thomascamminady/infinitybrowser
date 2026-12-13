import CanvasCore
import SwiftUI

/// The floating tool strip at the top of the window.
struct ToolbarView: View {
    @Bindable var store: CanvasStore
    @Binding var showingSwitcher: Bool

    var body: some View {
        HStack(spacing: 2) {
            ToolbarButton(symbol: "plus", help: "New Tab (⌘T)") { store.newTab() }
            ToolbarButton(symbol: "magnifyingglass", help: "Find Tab (⌘K)") { showingSwitcher.toggle() }
                .keyboardShortcut("k")

            Divider().frame(height: 22).padding(.horizontal, 4)

            ToolbarButton(symbol: store.toolLocked ? "lock.fill" : "lock.open",
                          help: "Keep selected tool active after drawing (Q)",
                          isActive: store.toolLocked) { store.toolLocked.toggle() }

            ForEach(Tool.allCases) { tool in
                ToolbarButton(symbol: tool.symbol,
                              help: "\(tool.label) — \(String(tool.key).uppercased())\(tool.numberKey.map { " or \($0)" } ?? "")",
                              isActive: store.tool == tool,
                              badge: tool.numberKey.map(String.init)) {
                    store.tool = tool
                    store.canvas?.window?.makeFirstResponder(store.canvas)
                }
            }

            Divider().frame(height: 22).padding(.horizontal, 4)

            ToolbarButton(symbol: "rectangle.3.group", help: "Tidy Up Tree (⌥⌘L)") { store.tidyUp() }
            ToolbarButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Zoom to Fit (⇧1)") { store.zoomToFitAll() }
            ToolbarButton(symbol: "questionmark.circle", help: "Keyboard Shortcuts (?)", isActive: store.showingHelp) {
                store.showingHelp.toggle()
            }
        }
        .floatingPanel()
    }
}

struct ToolbarButton: View {
    let symbol: String
    let help: String
    var isActive = false
    var badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 34, height: 32)
                .foregroundStyle(isActive ? Color.white : Color.primary.opacity(0.85))
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isActive ? Color.accentColor : (hovering ? Color.primary.opacity(0.08) : .clear))
                }
                .overlay(alignment: .bottomTrailing) {
                    if let badge {
                        Text(badge)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(isActive ? Color.white.opacity(0.8) : Color.secondary)
                            .padding(.trailing, 3)
                            .padding(.bottom, 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
        .accessibilityLabel(help.components(separatedBy: " (").first?.components(separatedBy: " — ").first ?? help)
        .accessibilityHint(help)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Zoom percentage and +/- buttons, bottom-left like Excalidraw.
struct ZoomControls: View {
    @Bindable var store: CanvasStore

    var body: some View {
        HStack(spacing: 0) {
            ToolbarButton(symbol: "minus", help: "Zoom Out (⌘−)") { store.zoom(by: 0.8) }
            Button { store.resetZoom() } label: {
                Text("\(Int((store.camera.zoom * 100).rounded()))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .frame(width: 52, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reset to 100% (⌘0)")
            ToolbarButton(symbol: "plus", help: "Zoom In (⌘=)") { store.zoom(by: 1.25) }
            Divider().frame(height: 22).padding(.horizontal, 4)
            ToolbarButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)") {
                store.canvas?.window?.undoManager?.undo()
            }
            ToolbarButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)") {
                store.canvas?.window?.undoManager?.redo()
            }
        }
        .floatingPanel()
    }
}

/// Alignment buttons shown while several items are selected.
struct ArrangeBar: View {
    @Bindable var store: CanvasStore

    var body: some View {
        HStack(spacing: 0) {
            ToolbarButton(symbol: "align.horizontal.left", help: "Align Left") { store.align(.left) }
            ToolbarButton(symbol: "align.horizontal.center", help: "Align Center") { store.align(.centerX) }
            ToolbarButton(symbol: "align.horizontal.right", help: "Align Right") { store.align(.right) }
            ToolbarButton(symbol: "align.vertical.top", help: "Align Top") { store.align(.top) }
            ToolbarButton(symbol: "align.vertical.center", help: "Align Middle") { store.align(.centerY) }
            ToolbarButton(symbol: "align.vertical.bottom", help: "Align Bottom") { store.align(.bottom) }
            Divider().frame(height: 22).padding(.horizontal, 4)
            ToolbarButton(symbol: "distribute.horizontal.center", help: "Distribute Horizontally") { store.distribute(.horizontal) }
            ToolbarButton(symbol: "distribute.vertical.center", help: "Distribute Vertically") { store.distribute(.vertical) }
            if !store.selectedNodeIDs.isEmpty {
                Divider().frame(height: 22).padding(.horizontal, 4)
                ToolbarButton(symbol: "rectangle.3.group", help: "Tidy Up Selected Trees") { store.tidyUp() }
            }
        }
        .floatingPanel()
    }
}
