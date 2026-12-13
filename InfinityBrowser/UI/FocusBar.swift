import CanvasCore
import SwiftUI

/// The bar above a page in focus mode, in the window's title bar: back to the canvas, the tab's
/// place in its tree (parents, then the tab, then its children), and a new child tab. Like a
/// browser's tab bar, but the tabs it shows are the ones this page is connected to.
struct FocusBar: View {
    @Bindable var store: CanvasStore

    private let maxChildren = 12

    var body: some View {
        HStack(spacing: 6) {
            Button {
                store.exitFocusMode()
            } label: {
                Label("Canvas", systemImage: "infinity")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .help("Show the canvas (\(shortcut("toggleFocusMode")), pinch in, or double-click the toolbar)")

            if store.config.focusMode.showTreeBar, let path = store.focusPath {
                Divider().frame(height: 14)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(path.ancestors) { node in
                            chip(node, isCurrent: false)
                            Image(systemName: "chevron.compact.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        chip(path.current, isCurrent: true)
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
                    .animation(.snappy(duration: 0.2), value: path.children.map(\.id))
                }
                .scrollBounceBehavior(.basedOnSize)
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
        .padding(.leading, store.focusBarLeadingInset)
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

    private func chip(_ node: BrowserNode, isCurrent: Bool) -> some View {
        let highlighted = store.focusBarHighlight == node.id
        let color = Color(nsColor: Theme.swatch(node.color ?? store.structure.colors[node.id]))
        return Button {
            store.switchFocusMode(to: node.id)
        } label: {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(node.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .frame(maxWidth: isCurrent ? 280 : 180)
            .background(Capsule().fill(isCurrent ? Color.primary.opacity(0.1)
                    : highlighted ? Color.accentColor.opacity(0.28) : Color.clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
        .help(node.url)
        .accessibilityLabel(isCurrent ? "\(node.displayName), current tab" : node.displayName)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func shortcut(_ name: String) -> String {
        store.keyBindings.menu[name]?.description ?? "no shortcut"
    }
}
