import CanvasCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: CanvasStore

    private var appearance: AppConfig.Appearance { store.config.appearance }
    private var minimapCorner: Corner { store.config.minimap.position }
    private var showsStylePanel: Bool { store.tool.isDrawing || store.selectedAnnotationCount > 0 }

    private var isFocused: Bool { store.focusModeTabID != nil }

    var body: some View {
        ZStack {
            CanvasRepresentable(store: store)
                .ignoresSafeArea()

            if isFocused {
                // Focus mode: just the page, with a tab bar in the title bar.
                VStack(spacing: 8) {
                    FocusBar(store: store)
                        .padding(.top, store.canvasBarHeight)
                    if !store.notices.isEmpty {
                        NoticeStack(store: store)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if let prompt = store.passwordPrompt {
                        PasswordSavePanel(store: store, prompt: prompt)
                            .padding(.top, store.config.tabs.headerHeight)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    if store.config.performance.showHUD {
                        HStack {
                            Spacer()
                            PerformanceHUD(stats: store.stats, tabs: store.document.nodes.count)
                        }
                        .padding(14)
                    }
                }
                .animation(.snappy(duration: 0.25), value: store.notices)
                .animation(.snappy(duration: 0.25), value: store.passwordPrompt)
                .transition(.opacity)
            } else {
                canvasChrome.transition(.opacity)
                UnreadArrows(store: store, insets: EdgeInsets(top: appearance.showToolbar ? store.toolbarBottom + 14 : store.canvasBarHeight + 18,
                                                              leading: 20, bottom: 76, trailing: 20))
                    .transition(.opacity)
            }

            if store.findBar != nil {
                FindBar(store: store)
                    .padding(.top, findBarTop)
                    .padding(.trailing, isFocused ? 14 : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isFocused ? .topTrailing : .top)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if store.showingHelp {
                ShortcutsHelp(store: store, isPresented: $store.showingHelp)
            }

            if store.showingSwitcher {
                TabSwitcher(store: store, isPresented: $store.showingSwitcher)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: isFocused)
        .animation(.snappy(duration: 0.2), value: store.findBar != nil)
        .ignoresSafeArea()
        .background(Color(nsColor: Theme.canvasBackground))
    }

    /// Below the toolbar on the canvas; below the tab's own toolbar in focus mode.
    private var findBarTop: CGFloat {
        if isFocused { return store.focusBarHeight + store.canvasBarHeight + store.config.tabs.headerHeight + 8 }
        return appearance.showToolbar ? store.toolbarBottom + 12 : store.canvasBarHeight + 14
    }

    private var canvasChrome: some View {
            VStack(spacing: 8) {
                if appearance.showToolbar {
                    ToolbarView(store: store)
                        .padding(.top, 10 + store.canvasBarHeight)
                }
                if !store.notices.isEmpty {
                    NoticeStack(store: store)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let prompt = store.passwordPrompt {
                    PasswordSavePanel(store: store, prompt: prompt)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                HStack(alignment: .top) {
                    if showsStylePanel {
                        StylePanel(store: store)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    Spacer()
                    if store.showMinimap, minimapCorner == .topRight { MinimapView(store: store) }
                }
                .padding(.horizontal, 14)
                .overlay(alignment: .topLeading) {
                    if store.showMinimap, minimapCorner == .topLeft, !showsStylePanel {
                        MinimapView(store: store).padding(.leading, 14)
                    }
                }

                Spacer()

                HStack(alignment: .bottom) {
                    if store.showMinimap, minimapCorner == .bottomLeft { MinimapView(store: store) }
                    if appearance.showZoomControls { ZoomControls(store: store) }
                    Spacer()
                    if store.selection.count > 1 {
                        ArrangeBar(store: store)
                    } else {
                        TreeBar(store: store)
                    }
                    Spacer()
                    if store.config.performance.showHUD { PerformanceHUD(stats: store.stats, tabs: store.document.nodes.count) }
                    if store.showMinimap, minimapCorner == .bottomRight { MinimapView(store: store) }
                }
                .padding(14)
            }
            // Without a toolbar, the canvas bar is the top edge.
            .padding(.top, appearance.showToolbar ? 0 : store.canvasBarHeight)
            .animation(.snappy(duration: 0.2), value: showsStylePanel)
            .animation(.snappy(duration: 0.2), value: store.toolbarCollapsed)
            .animation(.snappy(duration: 0.25), value: store.notices)
            .animation(.snappy(duration: 0.25), value: store.passwordPrompt)
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    let store: CanvasStore

    func makeNSView(context: Context) -> CanvasHost {
        let canvas = store.keptCanvas ?? CanvasView(store: store)
        store.keptCanvas = canvas
        return CanvasHost(canvas: canvas)
    }

    func updateNSView(_ nsView: CanvasHost, context: Context) {}
}

/// Holds a canvas's view while the canvas is in front of its window. The view outlives it (see
/// `CanvasStore.keptCanvas`), so switching canvases keeps their pages; a host made later, in this
/// window or another, takes the view over.
final class CanvasHost: NSView {
    init(canvas: CanvasView) {
        super.init(frame: .zero)
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
        addSubview(canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
}

/// Banners for things the user should know about: a recovered canvas, config errors, failed saves.
struct NoticeStack: View {
    @Bindable var store: CanvasStore

    var body: some View {
        VStack(spacing: 6) {
            ForEach(store.notices) { notice in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: notice.kind == .error ? "exclamationmark.octagon.fill"
                        : notice.kind == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(notice.kind == .error ? Color.red : notice.kind == .warning ? Color.orange : Color.accentColor)
                        .font(.system(size: 15))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(notice.title).font(.system(size: 13, weight: .semibold))
                        Text(notice.message)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let action = notice.action {
                        Button(actionTitle(action)) { perform(action) }
                            .controlSize(.small)
                    }
                    Button {
                        store.dismiss(notice)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dismiss")
                }
                .padding(12)
                .frame(maxWidth: 620)
                .glassEffect(.regular, in: .rect(cornerRadius: store.config.appearance.floatingPanelCornerRadius))
                .accessibilityElement(children: .contain)
            }
        }
        .padding(.horizontal, 14)
    }

    private func actionTitle(_ action: Notice.Action) -> String {
        switch action {
        case .reveal: "Show in Finder"
        case .openConfig: "Open Config"
        case .revealData: "Show Files"
        }
    }

    private func perform(_ action: Notice.Action) {
        switch action {
        case let .reveal(url): NSWorkspace.shared.activateFileViewerSelecting([url])
        case .openConfig: store.settings.openInEditor()
        case .revealData: store.revealDataFolder()
        }
    }
}

/// Frame rate and draw times (performance.showHUD).
struct PerformanceHUD: View {
    let stats: RenderStats
    let tabs: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Int(stats.fps.rounded())) fps").font(.system(size: 13, weight: .semibold).monospacedDigit())
            Group {
                Text(String(format: "draw %.1f ms · layout %.2f ms", stats.drawMilliseconds, stats.layoutMilliseconds))
                Text("\(tabs) tabs · \(stats.liveTabs) live · \(stats.snapshotTabs) stills")
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .floatingPanel()
        .allowsHitTesting(false)
    }
}

/// Rounded floating panel style used by all overlays.
struct FloatingPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(6)
            .glassEffect(.regular, in: .rect(cornerRadius: Theme.config.appearance.floatingPanelCornerRadius))
    }
}

extension View {
    func floatingPanel() -> some View { modifier(FloatingPanel()) }
}
