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
                .onAppear { appDelegate.store = store }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .defaultSize(width: 1440, height: 900)
        .commands { AppCommands(store: store) }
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

/// Menu bar commands. Single-key tool shortcuts live in `CanvasView.keyDown` so they never
/// interfere with typing into web pages.
struct AppCommands: Commands {
    let store: CanvasStore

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

        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.newTab() }
                .keyboardShortcut("t")
            Button("New Child Tab") {
                guard let parent = store.targetNodeID else { return store.newTab() }
                let id = store.openChild(of: parent, url: "", reveal: true)
                store.canvas?.focusAddressField(of: id)
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            Button("Open Location…") {
                if let id = store.targetNodeID { store.canvas?.focusAddressField(of: id) } else { store.newTab() }
            }
            .keyboardShortcut("l")
            Divider()
            Button("Close Tab") {
                let ids = Set(store.selectedNodeIDs)
                if !ids.isEmpty { store.closeNodes(ids) } else if let id = store.targetNodeID { store.closeNodes([id]) }
            }
            .keyboardShortcut("w")
            Divider()
            Button("Import Canvas…") { store.importDocument() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Export Canvas…") { store.exportDocument() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandGroup(after: .pasteboard) {
            Button("Duplicate") { store.duplicateSelection() }
                .keyboardShortcut("d")
        }

        CommandMenu("Tab") {
            Button("Back") { store.webView(for: store.targetNodeID)?.goBack() }
                .keyboardShortcut("[")
            Button("Forward") { store.webView(for: store.targetNodeID)?.goForward() }
                .keyboardShortcut("]")
            Button("Reload") { store.webView(for: store.targetNodeID)?.reload() }
                .keyboardShortcut("r")
            Divider()
            Button("Focus Tab") { if let id = store.targetNodeID { store.focusNode(id) } }
                .keyboardShortcut(.return)
            Button("Fill Window") { if let id = store.targetNodeID { store.fillWindow(with: id) } }
                .keyboardShortcut("f", modifiers: [.command, .option])
            Button("Collapse / Expand Children") { if let id = store.targetNodeID { store.toggleCollapsed(id) } }
                .keyboardShortcut(".", modifiers: [.command, .option])
            Button("Select Subtree") { if let id = store.targetNodeID { store.selectSubtree(of: id) } }
            Divider()
            Button("Next Tab") { store.cycleTabs(forward: true) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { store.cycleTabs(forward: false) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }

        CommandMenu("Arrange") {
            Button("Tidy Up Tree") { store.tidyUp() }
                .keyboardShortcut("l", modifiers: [.command, .option])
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
                .keyboardShortcut("]", modifiers: [.command, .option])
            Button("Send Drawing Behind Tabs") { store.setLayer(.back) }
                .keyboardShortcut("[", modifiers: [.command, .option])
            Divider()
            Toggle("Snap to Grid", isOn: Binding(get: { store.snapToGrid }, set: { store.snapToGrid = $0 }))
                .keyboardShortcut("'", modifiers: [.command, .shift])
        }

        CommandGroup(before: .toolbar) {
            Button("Zoom In") { store.zoom(by: 1.25) }
                .keyboardShortcut("=")
            Button("Zoom Out") { store.zoom(by: 0.8) }
                .keyboardShortcut("-")
            Button("Actual Size") { store.resetZoom() }
                .keyboardShortcut("0")
            Button("Zoom to Fit") { store.zoomToFitAll() }
                .keyboardShortcut("1", modifiers: [.command, .shift])
            Button("Zoom to Selection") { store.zoomToSelection() }
                .keyboardShortcut("2", modifiers: [.command, .shift])
            Divider()
            Toggle("Show Grid", isOn: Binding(get: { store.showGrid }, set: { store.showGrid = $0 }))
                .keyboardShortcut("'")
            Toggle("Show Minimap", isOn: Binding(get: { store.showMinimap }, set: { store.showMinimap = $0 }))
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Divider()
        }
    }
}
