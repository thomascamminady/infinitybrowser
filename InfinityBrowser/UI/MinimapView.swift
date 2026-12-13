import CanvasCore
import SwiftUI

/// A bird's-eye view of every tab and drawing. Click or drag to move the camera.
struct MinimapView: View {
    @Bindable var store: CanvasStore
    private let size = CGSize(width: 220, height: 140)

    private var worldBounds: CGRect {
        let viewport = store.camera.visibleWorldRect(viewSize: store.viewSize)
        let content = store.contentBounds ?? viewport
        return content.union(viewport).insetBy(dx: -200, dy: -200)
    }

    var body: some View {
        let world = worldBounds
        let scale = min(size.width / world.width, size.height / world.height)
        let offset = CGPoint(x: (size.width - world.width * scale) / 2, y: (size.height - world.height * scale) / 2)
        func map(_ rect: CGRect) -> CGRect {
            CGRect(x: (rect.minX - world.minX) * scale + offset.x, y: (rect.minY - world.minY) * scale + offset.y,
                   width: rect.width * scale, height: rect.height * scale)
        }

        return Canvas { context, _ in
            let visible = store.document.visibleNodeIDs
            let frames = Dictionary(store.document.nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
            var edges = Path()
            for node in store.document.nodes {
                guard let parent = node.parentID, visible.contains(node.id), visible.contains(parent),
                      let from = frames[parent] else { continue }
                let a = map(from), b = map(node.frame)
                edges.move(to: CGPoint(x: a.midX, y: a.midY))
                edges.addLine(to: CGPoint(x: b.midX, y: b.midY))
            }
            context.stroke(edges, with: .color(.secondary.opacity(0.6)), lineWidth: 1)

            for annotation in store.document.annotations {
                let r = map(annotation.bounds).insetBy(dx: -0.5, dy: -0.5)
                context.fill(Path(r), with: .color(Color(token: annotation.style.strokeColor).opacity(0.35)))
            }
            for node in store.document.nodes where visible.contains(node.id) {
                let r = map(node.frame)
                let selected = store.selection.contains(node.id)
                context.fill(Path(roundedRect: r, cornerRadius: 1.5),
                             with: .color(selected ? .accentColor : .primary.opacity(0.35)))
            }
            let viewport = map(store.camera.visibleWorldRect(viewSize: store.viewSize))
            context.stroke(Path(roundedRect: viewport, cornerRadius: 2), with: .color(.accentColor), lineWidth: 1.5)
            context.fill(Path(roundedRect: viewport, cornerRadius: 2), with: .color(.accentColor.opacity(0.08)))
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let worldPoint = CGPoint(x: (value.location.x - offset.x) / scale + world.minX,
                                     y: (value.location.y - offset.y) / scale + world.minY)
            var camera = store.camera
            camera.origin = CGPoint(x: worldPoint.x - store.viewSize.width / 2 / camera.zoom,
                                    y: worldPoint.y - store.viewSize.height / 2 / camera.zoom)
            store.canvas?.cancelCameraAnimation()
            store.camera = camera
        })
        .floatingPanel()
    }
}

/// ⌘K quick switcher: fuzzy-find a tab by title or address and fly to it.
struct TabSwitcher: View {
    @Bindable var store: CanvasStore
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    var body: some View {
        let results = Array(store.searchTabs(query).prefix(12))
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }

            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a tab…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17))
                        .focused($focused)
                        .onSubmit { open(results) }
                        .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(results.count - 1, 0)); return .handled }
                        .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                        .onKeyPress(.escape) { isPresented = false; return .handled }
                }
                .padding(14)

                if !results.isEmpty { Divider() }

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, node in
                            Button { store.jumpToTab(node.id); isPresented = false } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: node.parentID == nil ? "square.on.square" : "arrow.turn.down.right")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(node.displayTitle).lineLimit(1)
                                        Text(node.url.isEmpty ? "New Tab" : node.url)
                                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8)
                                    .fill(index == highlighted ? Color.accentColor.opacity(0.18) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 560)
            .glassEffect(.regular, in: .rect(cornerRadius: 16))
            .padding(.top, 90)
        }
        .onAppear { focused = true; highlighted = 0 }
        .onChange(of: query) { highlighted = 0 }
    }

    private func open(_ results: [BrowserNode]) {
        guard results.indices.contains(highlighted) else { return }
        store.jumpToTab(results[highlighted].id)
        isPresented = false
    }
}
