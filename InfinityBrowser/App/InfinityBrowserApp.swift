import AppKit
import CanvasCore
import SwiftUI
import WebKit

@main
struct InfinityBrowserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var browser: Browser

    init() {
        let browser = Browser()
        _browser = State(initialValue: browser)
        AppDelegate.launchingBrowser = browser
    }

    var body: some Scene {
        // The value is the window's id; each window shows its canvases as tabs (see `BrowserWindow`).
        WindowGroup(id: "canvas", for: String.self) { $windowID in
            CanvasWindow(browser: browser, windowID: windowID)
                .onAppear { appDelegate.browser = browser }
        } defaultValue: {
            browser.launchWindowID
        }
        // The browser reopens its windows itself, with their canvases (see `CanvasLibrary.windows`).
        .restorationBehavior(.disabled)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1440, height: 900)
        .commands { AppCommands(browser: browser, settings: browser.settings) }

        Window("Passwords", id: "passwords") {
            PasswordsView(passwords: browser.passwords)
        }
        .defaultSize(width: 760, height: 480)
        // It asks for Touch ID when it opens, so it shouldn't come back by itself at launch.
        .restorationBehavior(.disabled)
    }
}

/// A window: the canvas in front, and the canvas bar when it has more than one.
struct CanvasWindow: View {
    let browser: Browser
    let windowID: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let window = browser.window(for: windowID)
        let store = browser.store(for: window.selectedID)
        ZStack(alignment: .top) {
            // A new ContentView per canvas; the canvas's own view (and its pages) carries over.
            ContentView(store: store)
                .id(window.selectedID)
            if browser.showsCanvasBar(window) {
                CanvasBar(browser: browser, window: window, store: store)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: browser.showsCanvasBar(window))
        .background(WindowAccessor { browser.attach($0, to: windowID) })
        .frame(minWidth: 720, minHeight: 480)
        .navigationTitle(store.displayName)
        .onAppear {
            let openWindow = openWindow
            browser.openWindowAction = { openWindow(id: "canvas", value: $0) }
            browser.openPasswordsAction = { openWindow(id: "passwords") }
            browser.windowAppeared(windowID)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var browser: Browser? {
        didSet { Self.launchingBrowser = nil }
    }
    /// The app's browser before its first window hands it over, for links opened at launch.
    nonisolated(unsafe) static var launchingBrowser: Browser?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Before any window closes for quitting, so their canvases stay open for the next launch.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { browser?.beginTerminating() }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { browser?.willTerminate() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Canvases are the tabs here (see `CanvasBar`), not the system's window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        // ⌘1 … ⌘9 show a canvas, as they show a tab in Safari; they're not menu items.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.browser?.handleCanvasNumberKey(event) == true } ? nil : event
        }
    }

    /// Links opened with this app (e.g. when set as default browser) open as tabs in the front window.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            (browser ?? Self.launchingBrowser)?.open(urls: urls.map(\.absoluteString))
        }
    }
}

/// Menu bar commands, named and placed like Safari's where Safari has the same command. Every
/// shortcut comes from `keyboard.menu` in the config file. Single-key canvas shortcuts live in
/// `CanvasView.keyDown` so they never interfere with typing into web pages.
struct AppCommands: Commands {
    let browser: Browser
    let settings: ConfigStore

    /// The front window's canvas.
    private var store: CanvasStore? { browser.activeStore }
    private var noWindow: Bool { store == nil }

    private func key(_ name: String) -> KeyboardShortcut? { browser.keyBindings.shortcut(name) }

    /// A shortcut shared with Find Next / Find Previous (⌘G is also Group) finds while the find bar
    /// is open and does its other job otherwise.
    private func key(_ name: String, finding: Bool) -> KeyboardShortcut? {
        guard let shortcut = key(name) else { return nil }
        let findKeys = [key("findNext"), key("findPrevious")].compactMap(\.self)
        let others = ["group", "ungroup"].compactMap(key)
        let shared = finding ? others.contains(shortcut) : findKeys.contains(shortcut)
        guard shared else { return shortcut }
        return (store?.findBar != nil) == finding ? shortcut : nil
    }

    /// The tab that tab commands act on.
    private var targetTab: UUID? { store?.targetNodeID }
    /// Its web view, looked up when a command runs.
    private var webView: WKWebView? { store?.webView(for: targetTab) }

    var body: some Commands {
        // App and File menus. Grouped because a commands builder takes at most ten parts on older SDKs.
        Group {
            CommandGroup(replacing: .appInfo) {
                Button("About Infinity Browser") {
                    NSApp.orderFrontStandardAboutPanel(options: [
                        .credits: NSAttributedString(
                            string: "A browser where tabs are nodes in a tree on an infinite canvas.\nInspired by Canvas browser — canvasbrowser.io",
                            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
                        ),
                    ])
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { settings.openInEditor() }
                    .keyboardShortcut(key("openSettings"))
                Button("Passwords…") { browser.showPasswords() }
                    .keyboardShortcut(key("showPasswords"))
                Button("Reload Settings") { settings.reload(force: true) }
                    .keyboardShortcut(key("reloadSettings"))
                Button("Show Settings File in Finder") { settings.revealInFinder() }
                Button("Reset Settings to Defaults…") { confirmReset() }
            }

            // File
            CommandGroup(replacing: .newItem) {
                Button("New Canvas") { browser.newCanvas() }
                    .keyboardShortcut(key("newCanvas"))
                Button("New Private Canvas") { browser.newCanvas(isPrivate: true) }
                    .keyboardShortcut(key("newPrivateCanvas"))
                Button("New Window") { browser.newWindow() }
                    .keyboardShortcut(key("newWindow"))
                Button("New Tab") { store?.newTab() }
                    .keyboardShortcut(key("newTab"))
                    .disabled(noWindow)
                Button("New Private Tab") { store?.newTab(isPrivate: true) }
                    .keyboardShortcut(key("newPrivateTab"))
                    .disabled(noWindow)
                Button("New Child Tab") { store?.newChildTab() }
                    .keyboardShortcut(key("newChildTab"))
                    .disabled(noWindow)
                Button("Open Location…") {
                    guard let store else { return }
                    if let id = store.targetNodeID { store.canvas?.focusAddressField(of: id) } else { store.newTab() }
                }
                .keyboardShortcut(key("openLocation"))
                .disabled(noWindow)
                Divider()
                Button("Close Canvas") {
                    // The Passwords window in front closes instead.
                    if let window = browser.activeWindow, window.window === NSApp.mainWindow || window.window == nil {
                        browser.closeCanvas(window.selectedID)
                    } else {
                        NSApp.mainWindow?.performClose(nil)
                    }
                }
                .keyboardShortcut(key("closeCanvas"))
                Button("Close Window") { NSApp.mainWindow?.performClose(nil) }
                    .keyboardShortcut(key("closeWindow"))
                Button(closeTabTitle) {
                    guard let store else { return }
                    let ids = Set(store.selectedNodeIDs)
                    if !ids.isEmpty { store.closeNodes(ids) } else if let id = store.targetNodeID { store.closeNodes([id]) }
                }
                .keyboardShortcut(key("closeTab"))
                .disabled(noWindow)
                Divider()
                Button("Import…") { store?.importDocument() }
                    .keyboardShortcut(key("importCanvas"))
                    .disabled(noWindow)
                Button("Export Canvas…") { store?.exportDocument() }
                    .keyboardShortcut(key("exportCanvas"))
                    .disabled(noWindow)
                Button("Export as Excalidraw…") { store?.exportExcalidraw() }
                    .keyboardShortcut(key("exportExcalidraw"))
                    .disabled(noWindow)
                Menu("Restore from Backup") {
                    let backups = store?.backups ?? []
                    if backups.isEmpty {
                        Text("No backups yet")
                    } else {
                        ForEach(backups.prefix(30), id: \.url) { backup in
                            Button(backup.date.formatted(date: .abbreviated, time: .shortened)) { store?.restoreBackup(backup) }
                        }
                    }
                    Divider()
                    Button("Show Backups in Finder") { if let store { NSWorkspace.shared.open(store.storage.backupDirectory) } }
                }
                .disabled(noWindow)
                Button("Show Canvas Data in Finder") { store?.revealDataFolder() }
                    .disabled(noWindow)
            }

            // SwiftUI's Close and Close All: Close Window and Close Tab above do their jobs.
            CommandGroup(replacing: .saveItem) {}
        }

        // Edit
        CommandGroup(replacing: .textEditing) {
            Menu("Find") {
                Button("Find…") { store?.showFindBar() }
                    .keyboardShortcut(key("findInPage"))
                Button("Find Next") { store?.findNext(backwards: false) }
                    .keyboardShortcut(key("findNext", finding: true))
                Button("Find Previous") { store?.findNext(backwards: true) }
                    .keyboardShortcut(key("findPrevious", finding: true))
            }
            .disabled(noWindow)
            Button("AutoFill Password") { store?.autoFillPassword() }
                .keyboardShortcut(key("autoFillPassword"))
                .disabled(targetTab == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button("Duplicate") { store?.duplicateSelection() }
                .keyboardShortcut(key("duplicate"))
                .disabled(noWindow)
            Button("Copy as Excalidraw") { store?.copyAsExcalidraw() }
                .keyboardShortcut(key("copyAsExcalidraw"))
                .disabled(noWindow)
        }

        // View
        CommandGroup(before: .toolbar) {
            Button(store?.focusModeTabID == nil ? "Focus Mode" : "Show Canvas") { store?.toggleFocusMode() }
                .keyboardShortcut(key("toggleFocusMode"))
                .disabled(noWindow)
            Divider()
            Button("Stop") { webView?.stopLoading() }
                .keyboardShortcut(key("stopLoading"))
                .disabled(targetTab == nil)
            Button("Reload Page") { webView?.reload() }
                .keyboardShortcut(key("reload"))
                .disabled(targetTab == nil)
            Button("Reload Page From Origin") { webView?.reloadFromOrigin() }
                .keyboardShortcut(key("reloadFromOrigin"))
                .disabled(targetTab == nil)
            Divider()
            Button("Zoom In") { store?.zoomIn() }
                .keyboardShortcut(key("zoomIn"))
            Button("Zoom Out") { store?.zoomOut() }
                .keyboardShortcut(key("zoomOut"))
            Button("Actual Size") { store?.resetZoom() }
                .keyboardShortcut(key("actualSize"))
            Button("Zoom to Fit") { store?.zoomToFitAll() }
                .keyboardShortcut(key("zoomToFit"))
            Button("Zoom to Selection") { store?.zoomToSelection() }
                .keyboardShortcut(key("zoomToSelection"))
            Divider()
            Button("Zoom Page In") { changePageZoom { $0 * 1.1 } }
                .keyboardShortcut(key("pageZoomIn"))
                .disabled(targetTab == nil)
            Button("Zoom Page Out") { changePageZoom { $0 / 1.1 } }
                .keyboardShortcut(key("pageZoomOut"))
                .disabled(targetTab == nil)
            Button("Actual Page Size") { changePageZoom { _ in 1 } }
                .keyboardShortcut(key("pageZoomReset"))
                .disabled(targetTab == nil)
            Divider()
            Toggle("Show Grid", isOn: Binding(get: { store?.showGrid ?? false }, set: { store?.showGrid = $0 }))
                .keyboardShortcut(key("toggleGrid"))
                .disabled(noWindow)
            Toggle("Show Minimap", isOn: Binding(get: { store?.showMinimap ?? false }, set: { store?.setMinimapShown($0) }))
                .keyboardShortcut(key("toggleMinimap"))
                .disabled(noWindow)
            Button(store?.toolbarCollapsed == true ? "Expand Toolbar" : "Minimize Toolbar") {
                guard let store else { return }
                store.setToolbarCollapsed(!store.toolbarCollapsed)
            }
            .keyboardShortcut(key("toggleToolbar"))
            .disabled(noWindow || store?.config.appearance.showToolbar == false || store?.focusModeTabID != nil)
            Toggle("Always Show Canvas Bar", isOn: Binding(get: { browser.alwaysShowCanvasBar }, set: { browser.setAlwaysShowCanvasBar($0) }))
                .keyboardShortcut(key("toggleCanvasBar"))
            Divider()
        }

        CommandMenu("History") {
            // A page's history first, then the tabs you came from (see CanvasStore+BackForward).
            Button("Back") { store?.goBack() }
                .keyboardShortcut(key("back"))
                .disabled(store?.currentTab == nil)
            Button("Forward") { store?.goForward() }
                .keyboardShortcut(key("forward"))
                .disabled(store?.currentTab == nil)
            Divider()
            Button("Reopen Last Closed Tab") { store?.reopenClosedTab() }
                .keyboardShortcut(key("reopenClosedTab"))
                .disabled(store?.canReopenClosedTab != true)
            Button("Reopen Last Closed Canvas") { browser.reopenLastClosedCanvas() }
                .keyboardShortcut(key("reopenClosedCanvas"))
                .disabled(browser.library.recentlyClosed.isEmpty)
            Menu("Recently Closed Canvases") {
                let closed = browser.library.recentlyClosed
                if closed.isEmpty {
                    Text("No closed canvases")
                } else {
                    ForEach(closed.prefix(25)) { entry in
                        Button(entry.menuTitle) { browser.reopen(entry.id) }
                    }
                }
            }
            Divider()
            Button("Clear History…") { store?.confirmClearHistory() }
                .disabled(noWindow)
        }

        CommandMenu("Tab") {
            Button("Search Tabs…") { store?.showingSwitcher.toggle() }
                .keyboardShortcut(key("findTab"))
                .disabled(noWindow)
            Divider()
            Button("Go to Parent") { store?.go(.parent) }
                .keyboardShortcut(key("goToParent"))
                .disabled(targetTab == nil)
            Button("Go to Child") { store?.go(.child) }
                .keyboardShortcut(key("goToChild"))
                .disabled(targetTab == nil)
            Button("Go to Previous Sibling") { store?.go(.previousSibling) }
                .keyboardShortcut(key("goToPreviousSibling"))
                .disabled(targetTab == nil)
            Button("Go to Next Sibling") { store?.go(.nextSibling) }
                .keyboardShortcut(key("goToNextSibling"))
                .disabled(targetTab == nil)
            Button("Go to Previous Tree") { store?.goToTree(offset: -1) }
                .keyboardShortcut(key("goToPreviousTree"))
                .disabled(store?.document.nodes.isEmpty ?? true)
            Button("Go to Next Tree") { store?.goToTree(offset: 1) }
                .keyboardShortcut(key("goToNextTree"))
                .disabled(store?.document.nodes.isEmpty ?? true)
            Divider()
            Button("Go to Next Unread Tab") { store?.goToNextUnread() }
                .keyboardShortcut(key("goToNextUnread"))
                .disabled(!(store?.hasUnread ?? false))
            Button("Mark as Unread") { store?.markAsUnread() }
                .keyboardShortcut(key("markAsUnread"))
                .disabled(!(store?.canMarkUnread ?? false))
            Divider()
            Button("Zoom to Tab") { if let id = targetTab { store?.focusNode(id) } }
                .keyboardShortcut(key("focusTab"))
                .disabled(targetTab == nil)
            Button("Fill Window") { if let id = targetTab { store?.fillWindow(with: id) } }
                .keyboardShortcut(key("fillWindow"))
                .disabled(targetTab == nil)
            Button("Collapse / Expand Children") { if let id = targetTab { store?.toggleCollapsed(id) } }
                .keyboardShortcut(key("toggleChildren"))
                .disabled(targetTab == nil)
            Button("Select Subtree") { if let id = targetTab { store?.selectSubtree(of: id) } }
                .disabled(targetTab == nil)
            Button("Detach from Parent") { if let id = targetTab { store?.connect(id, to: nil) } }
                .keyboardShortcut(key("detachTab"))
                .disabled(targetTab == nil)
            Button("Label…") {
                guard let store else { return }
                let ids = store.selectedNodeIDs.isEmpty ? [store.targetNodeID].compactMap(\.self) : store.selectedNodeIDs
                if !ids.isEmpty { store.promptForLabel(ids) }
            }
            .keyboardShortcut(key("labelTab"))
            .disabled(targetTab == nil)
        }

        CommandMenu("Arrange") {
            Button("Tidy Up") { store?.tidyUp() }
                .keyboardShortcut(key("tidyUp"))
            Divider()
            Button("Group") { store?.groupSelection() }
                .keyboardShortcut(key("group", finding: false))
            Button("Ungroup") { store?.ungroupSelection() }
                .keyboardShortcut(key("ungroup", finding: false))
            Divider()
            Menu("Arrange As") {
                Button("Tree, Left to Right") { store?.tidyUp(mode: .tree, direction: .right) }
                Button("Tree, Top to Bottom") { store?.tidyUp(mode: .tree, direction: .down) }
                Button("Tree, Right to Left") { store?.tidyUp(mode: .tree, direction: .left) }
                Button("Tree, Bottom to Top") { store?.tidyUp(mode: .tree, direction: .up) }
                Divider()
                Button("Mind Map") { store?.tidyUp(mode: .mindmap) }
                Button("Radial") { store?.tidyUp(mode: .radial) }
            }
            Divider()
            Button("Align Left") { store?.align(.left) }
            Button("Align Center") { store?.align(.centerX) }
            Button("Align Right") { store?.align(.right) }
            Button("Align Top") { store?.align(.top) }
            Button("Align Middle") { store?.align(.centerY) }
            Button("Align Bottom") { store?.align(.bottom) }
            Divider()
            Button("Distribute Horizontally") { store?.distribute(.horizontal) }
            Button("Distribute Vertically") { store?.distribute(.vertical) }
            Divider()
            Button("Bring Drawing to Front") { store?.setLayer(.front) }
                .keyboardShortcut(key("bringToFront"))
            Button("Send Drawing Behind Tabs") { store?.setLayer(.back) }
                .keyboardShortcut(key("sendBehindTabs"))
            Divider()
            Toggle("Snap to Grid", isOn: Binding(get: { store?.snapToGrid ?? false }, set: { store?.snapToGrid = $0 }))
                .keyboardShortcut(key("toggleSnapToGrid"))
        }

        // Window, like Safari: switching tabs and moving them between canvases. The system adds its
        // own items for the canvas tabs (Show Next Canvas, Merge All Windows…).
        CommandGroup(after: .windowSize) {
            Divider()
            Button("Show Previous Canvas") { browser.selectCanvas(offset: -1) }
                .keyboardShortcut(key("previousCanvas"))
                .disabled(canvasCount < 2)
            Button("Show Next Canvas") { browser.selectCanvas(offset: 1) }
                .keyboardShortcut(key("nextCanvas"))
                .disabled(canvasCount < 2)
            Button("Move Canvas to New Window") { if let id = browser.activeCanvasID { browser.moveCanvasToNewWindow(id) } }
                .keyboardShortcut(key("moveCanvasToNewWindow"))
                .disabled(canvasCount < 2)
            Button("Merge All Windows") { browser.mergeAllWindows() }
                .keyboardShortcut(key("mergeAllWindows"))
                .disabled(browser.windowOrder.count < 2)
            Divider()
            Button("Show Previous Tab") { store?.cycleTabs(forward: false) }
                .keyboardShortcut(key("previousTab"))
                .disabled(noWindow)
            Button("Show Next Tab") { store?.cycleTabs(forward: true) }
                .keyboardShortcut(key("nextTab"))
                .disabled(noWindow)
            Button(moveToCanvasTitle) { store?.moveTabs(to: .newCanvas) }
                .keyboardShortcut(key("moveTabToNewCanvas"))
                .disabled(targetTab == nil)
            Menu(movingSeveral ? "Move Tabs to Canvas" : "Move Tab to Canvas") {
                Button("New Private Canvas") { store?.moveTabs(to: .newPrivateCanvas) }
                let others = browser.openCanvases.filter { $0.id != store?.canvasID }
                if !others.isEmpty { Divider() }
                ForEach(others, id: \.id) { canvas in
                    Button(canvas.isPrivate ? "\(canvas.name) (Private)" : canvas.name) { store?.moveTabs(to: .canvas(canvas.id)) }
                }
            }
            .disabled(targetTab == nil)
        }
    }

    private var closeTabTitle: String {
        (store?.selectedNodeIDs.count ?? 0) > 1 ? "Close Tabs" : "Close Tab"
    }

    private var movingSeveral: Bool { (store?.selectedNodeIDs.count ?? 0) > 1 }

    /// Canvases in the front window.
    private var canvasCount: Int { browser.activeWindow?.canvasIDs.count ?? 0 }

    private var moveToCanvasTitle: String { movingSeveral ? "Move Tabs to New Canvas" : "Move Tab to New Canvas" }

    private func changePageZoom(_ change: (CGFloat) -> CGFloat) {
        guard let store, let id = store.targetNodeID else { return }
        store.setPageZoom(id, change(store.node(id)?.pageZoom ?? 1))
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset settings to defaults?"
        alert.informativeText = "Your current file is kept next to it as config.previous.json."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { settings.resetToDefaults() }
    }
}
