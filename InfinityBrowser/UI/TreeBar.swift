import SwiftUI

/// The canvas's trees, at the bottom of the canvas: the same chips as in the focus bar, so a tree
/// is found the same way on the canvas and in focus mode. Click one to go back to where you were
/// in it, drag it onto a canvas tab to move it. Shown when there are two trees or more, giving
/// way to the arrange bar while several things are selected.
struct TreeBar: View {
    @Bindable var store: CanvasStore

    var body: some View {
        // The trees are read here, not in the content view, so a tab being moved doesn't re-render
        // the rest of the canvas chrome; the chips re-render only when the trees change.
        let trees = store.config.appearance.showTreeBar ? store.trees : []
        if trees.count > 1 {
            TreeChips(store: store, trees: trees, current: store.currentTree)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct TreeChips: View, Equatable {
    let store: CanvasStore
    let trees: [TreeSummary]
    let current: UUID?

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.store === b.store && a.trees == b.trees && a.current == b.current
    }

    private var chips: some View {
        HStack(spacing: 4) {
            ForEach(trees) { tree in
                TreeChip(store: store, tree: tree, isCurrent: tree.id == current).id(tree.id)
            }
        }
        .padding(.horizontal, 5)
        .animation(.snappy(duration: 0.2), value: trees.map(\.id))
        .animation(.snappy(duration: 0.15), value: current)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // At their own width, as in the focus bar's scroll view: a short name doesn't stretch.
            chips.fixedSize(horizontal: true, vertical: false)
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) { chips }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: 720)
                    .onChange(of: current) { _, root in
                        guard let root else { return }
                        withAnimation(.snappy(duration: 0.2)) { scroller.scrollTo(root, anchor: .center) }
                    }
                    .onAppear { if let current { scroller.scrollTo(current, anchor: .center) } }
            }
        }
        .frame(height: 32)
        .floatingPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trees")
    }
}
