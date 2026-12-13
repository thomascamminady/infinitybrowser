import CanvasCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: CanvasStore
    @State private var showingSwitcher = false

    var body: some View {
        ZStack {
            CanvasRepresentable(store: store)
                .ignoresSafeArea()

            VStack {
                HStack(alignment: .top) {
                    Spacer()
                    ToolbarView(store: store, showingSwitcher: $showingSwitcher)
                    Spacer()
                }
                .padding(.top, 10)

                HStack(alignment: .top) {
                    if store.tool.isDrawing || !store.selectedAnnotations.isEmpty {
                        StylePanel(store: store)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.leading, 14)
                .padding(.top, 4)

                Spacer()

                HStack(alignment: .bottom) {
                    ZoomControls(store: store)
                    Spacer()
                    if store.selection.count > 1 {
                        ArrangeBar(store: store)
                    }
                    Spacer()
                    if store.showMinimap {
                        MinimapView(store: store)
                    }
                }
                .padding(14)
            }
            .animation(.snappy(duration: 0.2), value: store.tool.isDrawing || !store.selectedAnnotations.isEmpty)

            if store.showingHelp {
                ShortcutsHelp(isPresented: $store.showingHelp)
            }

            if showingSwitcher {
                TabSwitcher(store: store, isPresented: $showingSwitcher)
            }
        }
        .ignoresSafeArea()
        .background(Color(nsColor: Theme.canvasBackground))
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    let store: CanvasStore

    func makeNSView(context: Context) -> CanvasView {
        CanvasView(store: store)
    }

    func updateNSView(_ nsView: CanvasView, context: Context) {}
}

/// Rounded floating panel style used by all overlays.
struct FloatingPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(6)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}

extension View {
    func floatingPanel() -> some View { modifier(FloatingPanel()) }
}
