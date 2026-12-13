import AppKit
import CanvasCore
import SwiftUI

@main
struct InfinityBrowserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = CanvasStore()

    var body: some Scene {
        Window("Infinity Browser", id: "canvas") {
            ContentView(store: store)
                .frame(minWidth: 720, minHeight: 480)
                .onAppear {
                    appDelegate.store = store
                    store.startConfig()
                    if let request = store.environment.benchmark { BenchmarkRunner.start(request, store: store) }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1440, height: 900)
        .commands { AppCommands(store: store, settings: store.settings) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var store: CanvasStore?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { store?.saveNow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// Links opened with this app (e.g. when set as default browser) land on the canvas.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls { store?.addNode(url: url.absoluteString) }
        }
    }
}

/// Menu bar commands. Every shortcut comes from `keyboard.menu` in the config file.
/// Single-key canvas shortcuts live in `CanvasView.keyDown` so they never interfere with
/// typing into web pages.
struct AppCommands: Commands {
    let store: CanvasStore
    let settings: ConfigStore

    private func key(_ name: String) -> KeyboardShortcut? { store.keyBindings.shortcut(name) }

    /// A shortcut shared with Find Next / Find Previous (⌘G is also Group) finds while the find bar
    /// is open and does its other job otherwise.
    private func key(_ name: String, finding: Bool) -> KeyboardShortcut? {
        guard let shortcut = key(name) else { return nil }
        let findKeys = [key("findNext"), key("findPrevious")].compactMap(\.self)
        let others = ["group", "ungroup"].compactMap(key)
        let shared = finding ? others.contains(shortcut) : findKeys.contains(shortcut)
        guard shared else { return shortcut }
        return (store.findBar != nil) == finding ? shortcut : nil
    }

    var body: some Commands {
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
            Button("Reload Settings") { settings.reload(force: true) }
                .keyboardShortcut(key("reloadSettings"))
            Button("Show Settings File in Finder") { settings.revealInFinder() }
            Button("Reset Settings to Defaults…") { confirmReset() }
            Divider()
            Button("Clear Browsing History…") { store.confirmClearHistory() }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.newTab() }
                .keyboardShortcut(key("newTab"))
            Button("New Child Tab") { store.newChildTab() }
                .keyboardShortcut(key("newChildTab"))
            Button("Open Location…") {
                if let id = store.targetNodeID { store.canvas?.focusAddressField(of: id) } else { store.newTab() }
            }
            .keyboardShortcut(key("openLocation"))
            Divider()
            Button("Close Tab") {
                let ids = Set(store.selectedNodeIDs)
                if !ids.isEmpty { store.closeNodes(ids) } else if let id = store.targetNodeID { store.closeNodes([id]) }
            }
            .keyboardShortcut(key("closeTab"))
            Button("Reopen Closed Tab") { store.reopenClosedTab() }
                .keyboardShortcut(key("reopenClosedTab"))
                .disabled(!store.canReopenClosedTab)
            Divider()
            Button("Import Canvas…") { store.importDocument() }
                .keyboardShortcut(key("importCanvas"))
            Button("Export Canvas…") { store.exportDocument() }
                .keyboardShortcut(key("exportCanvas"))
            Button("Export as Excalidraw…") { store.exportExcalidraw() }
                .keyboardShortcut(key("exportExcalidraw"))
            Menu("Restore from Backup") {
                let backups = store.backups
                if backups.isEmpty {
                    Text("No backups yet")
                } else {
                    ForEach(backups.prefix(30), id: \.url) { backup in
                        Button(backup.date.formatted(date: .abbreviated, time: .shortened)) { store.restoreBackup(backup) }
                    }
                }
                Divider()
                Button("Show Backups in Finder") { NSWorkspace.shared.open(store.storage.backupDirectory) }
            }
            Button("Show Canvas Data in Finder") { store.revealDataFolder() }
        }

        CommandGroup(replacing: .textEditing) {
            Menu("Find") {
                Button("Find…") { store.showFindBar() }
                    .keyboardShortcut(key("findInPage"))
                Button("Find Next") { store.findNext(backwards: false) }
                    .keyboardShortcut(key("findNext", finding: true))
                Button("Find Previous") { store.findNext(backwards: true) }
                    .keyboardShortcut(key("findPrevious", finding: true))
            }
        }

        CommandGroup(after: .pasteboard) {
            Button("Duplicate") { store.duplicateSelection() }
                .keyboardShortcut(key("duplicate"))
            Button("Copy as Excalidraw") { store.copyAsExcalidraw() }
                .keyboardShortcut(key("copyAsExcalidraw"))
        }

        CommandMenu("Tab") {
            Button("Back") { store.webView(for: store.targetNodeID)?.goBack() }
                .keyboardShortcut(key("back"))
            Button("Forward") { store.webView(for: store.targetNodeID)?.goForward() }
                .keyboardShortcut(key("forward"))
            Button("Reload") { store.webView(for: store.targetNodeID)?.reload() }
                .keyboardShortcut(key("reload"))
            Divider()
            Button("Find Tab…") { store.showingSwitcher.toggle() }
                .keyboardShortcut(key("findTab"))
            Button(store.focusModeTabID == nil ? "Focus Mode" : "Show Canvas") { store.toggleFocusMode() }
                .keyboardShortcut(key("toggleFocusMode"))
            Button("Zoom to Tab") { if let id = store.targetNodeID { store.focusNode(id) } }
                .keyboardShortcut(key("focusTab"))
            Button("Fill Window") { if let id = store.targetNodeID { store.fillWindow(with: id) } }
                .keyboardShortcut(key("fillWindow"))
            Button("Collapse / Expand Children") { if let id = store.targetNodeID { store.toggleCollapsed(id) } }
                .keyboardShortcut(key("toggleChildren"))
            Button("Select Subtree") { if let id = store.targetNodeID { store.selectSubtree(of: id) } }
            Button("Detach from Parent") { if let id = store.targetNodeID { store.connect(id, to: nil) } }
                .keyboardShortcut(key("detachTab"))
            Button("Label…") {
                let ids = store.selectedNodeIDs.isEmpty ? [store.targetNodeID].compactMap(\.self) : store.selectedNodeIDs
                if !ids.isEmpty { store.promptForLabel(ids) }
            }
            .keyboardShortcut(key("labelTab"))
            Divider()
            Button("Zoom Page In") { if let id = store.targetNodeID { store.setPageZoom(id, (store.node(id)?.pageZoom ?? 1) * 1.1) } }
                .keyboardShortcut(key("pageZoomIn"))
            Button("Zoom Page Out") { if let id = store.targetNodeID { store.setPageZoom(id, (store.node(id)?.pageZoom ?? 1) / 1.1) } }
                .keyboardShortcut(key("pageZoomOut"))
            Button("Actual Page Size") { if let id = store.targetNodeID { store.setPageZoom(id, 1) } }
                .keyboardShortcut(key("pageZoomReset"))
            Divider()
            Button("Next Tab") { store.cycleTabs(forward: true) }
                .keyboardShortcut(key("nextTab"))
            Button("Previous Tab") { store.cycleTabs(forward: false) }
                .keyboardShortcut(key("previousTab"))
        }

        CommandMenu("Arrange") {
            Button("Tidy Up") { store.tidyUp() }
                .keyboardShortcut(key("tidyUp"))
            Divider()
            Button("Group") { store.groupSelection() }
                .keyboardShortcut(key("group", finding: false))
            Button("Ungroup") { store.ungroupSelection() }
                .keyboardShortcut(key("ungroup", finding: false))
            Divider()
            Menu("Arrange As") {
                Button("Tree, Left to Right") { store.tidyUp(mode: .tree, direction: .right) }
                Button("Tree, Top to Bottom") { store.tidyUp(mode: .tree, direction: .down) }
                Button("Tree, Right to Left") { store.tidyUp(mode: .tree, direction: .left) }
                Button("Tree, Bottom to Top") { store.tidyUp(mode: .tree, direction: .up) }
                Divider()
                Button("Mind Map") { store.tidyUp(mode: .mindmap) }
                Button("Radial") { store.tidyUp(mode: .radial) }
            }
            Divider()
            Button("Align Left") { store.align(.left) }
            Button("Align Center") { store.align(.centerX) }
            Button("Align Right") { store.align(.right) }
            Button("Align Top") { store.align(.top) }
            Button("Align Middle") { store.align(.centerY) }
            Button("Align Bottom") { store.align(.bottom) }
            Divider()
            Button("Distribute Horizontally") { store.distribute(.horizontal) }
            Button("Distribute Vertically") { store.distribute(.vertical) }
            Divider()
            Button("Bring Drawing to Front") { store.setLayer(.front) }
                .keyboardShortcut(key("bringToFront"))
            Button("Send Drawing Behind Tabs") { store.setLayer(.back) }
                .keyboardShortcut(key("sendBehindTabs"))
            Divider()
            Toggle("Snap to Grid", isOn: Binding(get: { store.snapToGrid }, set: { store.snapToGrid = $0 }))
                .keyboardShortcut(key("toggleSnapToGrid"))
        }

        CommandGroup(before: .toolbar) {
            Button("Zoom In") { store.zoomIn() }
                .keyboardShortcut(key("zoomIn"))
            Button("Zoom Out") { store.zoomOut() }
                .keyboardShortcut(key("zoomOut"))
            Button("Actual Size") { store.resetZoom() }
                .keyboardShortcut(key("actualSize"))
            Button("Zoom to Fit") { store.zoomToFitAll() }
                .keyboardShortcut(key("zoomToFit"))
            Button("Zoom to Selection") { store.zoomToSelection() }
                .keyboardShortcut(key("zoomToSelection"))
            Divider()
            Toggle("Show Grid", isOn: Binding(get: { store.showGrid }, set: { store.showGrid = $0 }))
                .keyboardShortcut(key("toggleGrid"))
            Toggle("Show Minimap", isOn: Binding(get: { store.showMinimap }, set: { store.showMinimap = $0 }))
                .keyboardShortcut(key("toggleMinimap"))
            Divider()
        }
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
