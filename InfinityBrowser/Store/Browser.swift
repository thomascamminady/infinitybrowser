import AppKit
import CanvasCore
import Observation
import WebKit

/// What a window holds: canvases, shown as tabs in a bar across the top of the window, one in
/// front. Each canvas is a group of tabs with its own drawings and files; the settings and the
/// browsing history are shared.
@MainActor
@Observable
final class BrowserWindow: Identifiable {
    let id: String
    /// Left to right, as in the canvas bar.
    var canvasIDs: [String]
    var selectedID: String
    /// While tabs are dragged up from the canvas: the canvas tab (or new-canvas button) under the pointer.
    var dropTarget: CanvasDropTarget?
    /// The canvas tab whose name is being edited.
    var renamingID: String?
    /// A canvas that just received tabs, highlighted for a moment.
    var receivedID: String?
    @ObservationIgnored weak var window: NSWindow?
    /// The canvas tabs and the + button in window coordinates (top-left origin), to drop tabs on.
    @ObservationIgnored var tabFrames: [String: CGRect] = [:]
    @ObservationIgnored var newCanvasButtonFrame: CGRect = .null

    init(id: String, canvasIDs: [String], selectedID: String? = nil) {
        self.id = id
        self.canvasIDs = canvasIDs
        self.selectedID = selectedID.flatMap { canvasIDs.contains($0) ? $0 : nil } ?? canvasIDs.first ?? CanvasLibrary.mainID
    }

    /// What to reopen at the next launch: private canvases are left out.
    var layout: CanvasLibrary.WindowLayout {
        let kept = canvasIDs.filter { !Browser.isPrivateCanvas($0) }
        return CanvasLibrary.WindowLayout(id: id, canvases: kept, selected: kept.contains(selectedID) ? selectedID : kept.first)
    }

    func dropTarget(at point: CGPoint) -> CanvasDropTarget? {
        if newCanvasButtonFrame.insetBy(dx: -4, dy: -4).contains(point) { return .newCanvas }
        return canvasIDs.first { tabFrames[$0]?.contains(point) == true }.map { .canvas($0) }
    }
}

/// Where tabs dragged onto the canvas bar go.
enum CanvasDropTarget: Equatable {
    case canvas(String)
    case newCanvas
}

/// The app's windows and canvases.
///
/// Closing a canvas keeps it (History ▸ Recently Closed Canvases brings it back) unless nothing in
/// it is worth keeping. The windows and canvases open at quit come back at the next launch. A
/// private canvas is never written anywhere and is gone when it closes.
@MainActor
@Observable
final class Browser {
    let environment: AppEnvironment
    let settings: ConfigStore
    let history: SharedHistory
    let passwords: PasswordStore
    /// Which canvases exist and which are open; the menus list its closed ones.
    private(set) var library: CanvasLibrary
    /// The windows on screen, oldest first.
    private(set) var windowOrder: [String] = []
    /// The front window; menu commands act on the canvas in front of it.
    private(set) var activeWindowID: String?
    /// View ▸ Always Show Canvas Bar: the bar shows even when a window has one canvas.
    private(set) var alwaysShowCanvasBar: Bool

    @ObservationIgnored private var windowsByID: [String: BrowserWindow] = [:]
    @ObservationIgnored private var stores: [String: CanvasStore] = [:]
    @ObservationIgnored private var started: Set<String> = []
    /// What a brand-new canvas should do once it is on screen.
    @ObservationIgnored private var pendingStarts: [String: CanvasStart] = [:]
    @ObservationIgnored private let launchLayouts: [CanvasLibrary.WindowLayout]
    @ObservationIgnored private var restoredLaunchWindows = false
    /// Tabs on their way to a canvas that isn't loaded yet (in memory: private tabs never touch the disk).
    @ObservationIgnored private var handedOver: [String: (document: CanvasDocument, tabStates: [UUID: Data])] = [:]
    @ObservationIgnored private var windowObservers: [String: [NSObjectProtocol]] = [:]
    /// Links opened with the app before its first window was up.
    @ObservationIgnored private var pendingURLs: [String] = []
    static let privatePrefix = "private-"
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private let writer = SaveQueue()
    /// Opens a window by its id (SwiftUI's `openWindow`, handed over by the first window).
    @ObservationIgnored var openWindowAction: ((String) -> Void)?
    /// Opens the Passwords window.
    @ObservationIgnored var openPasswordsAction: (() -> Void)?

    enum CanvasStart {
        /// A new, empty canvas: one blank tab with the address field ready, like Safari.
        case blankTab
        /// Tabs moved or opened into the canvas: show them all.
        case showAll
    }

    init(environment: AppEnvironment = .current) {
        self.environment = environment
        let settings = ConfigStore(fileURL: environment.configURL)
        self.settings = settings
        history = SharedHistory(directory: environment.dataDirectory, settings: settings)
        passwords = PasswordStore(environment: environment, settings: settings)
        let library = CanvasLibrary.load(from: environment.dataDirectory)
        self.library = library
        // Benchmarks and UI tests run on the main canvas only.
        launchLayouts = environment.benchmark != nil || environment.isTesting
            ? [CanvasLibrary.WindowLayout(id: "window-main", canvases: [CanvasLibrary.mainID])] : library.launchWindows
        alwaysShowCanvasBar = !environment.isTesting && UserDefaults.standard.bool(forKey: "alwaysShowCanvasBar")
    }

    /// The window that opens first at launch.
    var launchWindowID: String { launchLayouts.first?.id ?? "window-main" }

    var windows: [BrowserWindow] { windowOrder.compactMap { windowsByID[$0] } }
    var activeWindow: BrowserWindow? { activeWindowID.flatMap { windowsByID[$0] } }
    /// The canvas in front of the front window.
    var activeCanvasID: String? { activeWindow?.selectedID }
    var activeStore: CanvasStore? { activeCanvasID.flatMap { stores[$0] } }

    /// Shortcuts for the menus when no window is in front.
    var keyBindings: KeyBindings { activeStore?.keyBindings ?? KeyBindings(settings.config.keyboard) }

    func forEachStore(_ body: (CanvasStore) -> Void) { stores.values.forEach(body) }

    // MARK: Private browsing

    /// Cookies and storage shared by every private tab and canvas, never written to disk.
    @ObservationIgnored private var privateSession: WKWebsiteDataStore?

    func privateDataStore() -> WKWebsiteDataStore {
        if let privateSession { return privateSession }
        let session = WKWebsiteDataStore.nonPersistent()
        privateSession = session
        return session
    }

    /// Once no private tab is left in any canvas, their sign-ins and storage go with them, and the
    /// next private tab starts clean.
    func endPrivateSessionIfUnused() {
        guard privateSession != nil, !stores.values.contains(where: \.hasPrivateTabs),
              !handedOver.values.contains(where: { !$0.document.privateTabIDs.isEmpty }),
              !windowsByID.values.contains(where: { $0.canvasIDs.contains(where: Self.isPrivateCanvas) })
        else { return }
        privateSession = nil
    }

    var hasPrivateSession: Bool { privateSession != nil }

    /// App menu ▸ Passwords….
    func showPasswords() {
        openPasswordsAction?()
        NSApp.activate()
    }

    /// The store for a canvas, loading it the first time.
    func store(for id: String) -> CanvasStore {
        if let store = stores[id] { return store }
        let handover = handedOver.removeValue(forKey: id)
        let store = CanvasStore(environment: environment.forCanvas(id), settings: settings, history: history, passwords: passwords,
                                isPrivate: Self.isPrivateCanvas(id), startingWith: handover?.document)
        store.browser = self
        stores[id] = store
        for (tab, data) in handover?.tabStates ?? [:] { store.writeTabState(data, for: tab, synchronously: true) }
        return store
    }

    static func isPrivateCanvas(_ id: String) -> Bool { id.hasPrefix(privatePrefix) }

    /// What a canvas tab says: the canvas's name, also before it is loaded.
    func canvasName(_ id: String) -> String {
        if let store = stores[id] { return store.displayName }
        let name = library.entry(id)?.name ?? ""
        if !name.isEmpty { return name }
        return Self.isPrivateCanvas(id) ? "Private Canvas" : "Canvas"
    }

    /// Every open canvas, window by window, for the Move to Canvas menus.
    var openCanvases: [(id: String, name: String, isPrivate: Bool)] {
        windows.flatMap { window in window.canvasIDs.map { (id: $0, name: canvasName($0), isPrivate: Self.isPrivateCanvas($0)) } }
    }

    func window(containing canvasID: String) -> BrowserWindow? {
        windowsByID.values.first { $0.canvasIDs.contains(canvasID) }
    }

    func showsCanvasBar(_ window: BrowserWindow) -> Bool { window.canvasIDs.count > 1 || alwaysShowCanvasBar }

    func setAlwaysShowCanvasBar(_ shown: Bool) {
        alwaysShowCanvasBar = shown
        if !environment.isTesting { UserDefaults.standard.set(shown, forKey: "alwaysShowCanvasBar") }
        windowsByID.values.forEach(updateCanvasBar)
    }

    private func updateCanvasBar(_ window: BrowserWindow) {
        let shown = showsCanvasBar(window)
        for id in window.canvasIDs { stores[id]?.setCanvasBarShown(shown) }
    }

    // MARK: Windows

    /// The window with this id: one restored at launch, one opened from the menus, or (asked for by
    /// the system) a new one with a new canvas.
    func window(for id: String) -> BrowserWindow {
        if let window = windowsByID[id] { return window }
        let open = Set(windowsByID.values.flatMap(\.canvasIDs))
        let layout = launchLayouts.first { $0.id == id }
        var canvases = (layout?.canvases ?? []).filter { !open.contains($0) }
        if canvases.isEmpty {
            let canvas = makeCanvasID(isPrivate: false)
            pendingStarts[canvas] = .blankTab
            canvases = [canvas]
        }
        let window = BrowserWindow(id: id, canvasIDs: canvases, selectedID: layout?.selected)
        windowsByID[id] = window
        return window
    }

    /// A window is on screen.
    func windowAppeared(_ id: String) {
        let window = window(for: id)
        if !windowOrder.contains(id) { windowOrder.append(id) }
        if activeWindow == nil { activeWindowID = id }
        for canvas in window.canvasIDs where !Self.isPrivateCanvas(canvas) { library.opened(canvas) }
        showCanvas(window.selectedID)
        saveLayout()
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            let store = store(for: window.selectedID)
            store.whenOnScreen { for url in urls { store.addNode(url: url) } }
        }

        // The rest of the windows that were open at quit.
        if !restoredLaunchWindows {
            restoredLaunchWindows = true
            for layout in launchLayouts where windowsByID[layout.id] == nil {
                _ = self.window(for: layout.id)
                openWindowAction?(layout.id)
            }
        }
    }

    /// The window's AppKit window exists: keep its place on screen, and follow which window is in front.
    func attach(_ nsWindow: NSWindow, to id: String) {
        let window = window(for: id)
        guard window.window !== nsWindow else { return }
        window.window = nsWindow
        nsWindow.tabbingMode = .disallowed
        let name = "Window \(id)"
        if nsWindow.frameAutosaveName != name {
            // A window from before canvases were tabs kept its place under its canvas's name.
            if !nsWindow.setFrameUsingName(name), let first = window.canvasIDs.first { nsWindow.setFrameUsingName("Canvas \(first)") }
            nsWindow.setFrameAutosaveName(name)
        }
        windowObservers[id]?.forEach(NotificationCenter.default.removeObserver)
        let center = NotificationCenter.default
        // The main window, not the key one: a panel can be key while menu commands still belong
        // to the window behind it.
        windowObservers[id] = [
            center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nsWindow, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.activateWindow(id) }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: nsWindow, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowWillClose(id) }
            },
        ]
        if nsWindow.isMainWindow { activateWindow(id) }
    }

    func activateWindow(_ id: String) {
        if activeWindowID != id, windowsByID[id] != nil { activeWindowID = id }
    }

    /// The window is closing: its canvases close with it (kept for Recently Closed Canvases). The
    /// last window keeps them open instead, so closing it to quit brings them back at launch.
    func windowWillClose(_ id: String) {
        guard !isTerminating, let window = windowsByID.removeValue(forKey: id) else { return }
        windowOrder.removeAll { $0 == id }
        windowObservers.removeValue(forKey: id)?.forEach(NotificationCenter.default.removeObserver)
        if activeWindowID == id { activeWindowID = windowOrder.last }
        let othersOpen = !windowOrder.isEmpty
        for canvas in window.canvasIDs { canvasClosed(canvas, othersOpen: othersOpen) }
        if othersOpen {
            saveLayout()
        } else {
            let layout = window.layout
            library.windows = layout.canvases.isEmpty ? [] : [layout]
            saveLibrary(synchronously: true)
        }
    }

    /// Quitting: windows that close from here on stay open for the next launch.
    func beginTerminating() { isTerminating = true }

    /// Quitting: save every canvas and remember which windows were open.
    func willTerminate() {
        isTerminating = true
        for (id, store) in stores where !store.isPrivateCanvas {
            store.saveNow()
            library.describe(id, name: store.document.name, tabCount: store.document.nodes.count)
        }
        let layouts = windows.map(\.layout).filter { !$0.canvases.isEmpty }
        if !layouts.isEmpty { library.windows = layouts }
        history.save(synchronously: true)
        saveLibrary(synchronously: true)
    }

    // MARK: Canvases

    /// A canvas comes to the front of its window: load it, and give a new one its first tab.
    private func showCanvas(_ id: String) {
        let store = store(for: id)
        if let window = window(containing: id) { updateCanvasBar(window) }
        guard started.insert(id).inserted else { return }
        store.startConfig()
        if id == CanvasLibrary.mainID, let request = environment.benchmark { BenchmarkRunner.start(request, store: store) }
        switch pendingStarts.removeValue(forKey: id) {
        case .blankTab: store.whenOnScreen { if store.document.nodes.isEmpty { store.newTab() } }
        case .showAll: store.whenOnScreen { store.zoomToFitAll() }
        case nil:
            if store.document.nodes.isEmpty, id != CanvasLibrary.mainID {
                store.whenOnScreen { if store.document.nodes.isEmpty { store.newTab() } }
            }
        }
    }

    /// Clicking a canvas tab, ⌃⇥, ⌘1…: brings a canvas to the front of its window.
    func select(_ canvasID: String, in window: BrowserWindow) {
        guard window.canvasIDs.contains(canvasID) else { return }
        if window.renamingID != canvasID { window.renamingID = nil }
        window.selectedID = canvasID
        showCanvas(canvasID)
        saveLayout()
    }

    /// Window ▸ Show Next Canvas / Show Previous Canvas, wrapping around.
    func selectCanvas(offset: Int) {
        guard let window = activeWindow, window.canvasIDs.count > 1,
              let index = window.canvasIDs.firstIndex(of: window.selectedID) else { return }
        let count = window.canvasIDs.count
        select(window.canvasIDs[((index + offset) % count + count) % count], in: window)
    }

    /// ⌘1 … ⌘8 show that canvas, ⌘9 the last one, as in Safari.
    func selectCanvas(number: Int) {
        guard let window = activeWindow, !window.canvasIDs.isEmpty, number >= 1 else { return }
        let index = number == 9 ? window.canvasIDs.count - 1 : number - 1
        guard window.canvasIDs.indices.contains(index) else { return }
        select(window.canvasIDs[index], in: window)
    }

    /// ⌘1 … ⌘9 in a window with several canvases, unless the config gives those keys another job.
    /// Returns true when the key was used.
    func handleCanvasNumberKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad]) == .command,
              let digit = event.charactersIgnoringModifiers.flatMap({ Int($0) }), (1...9).contains(digit),
              let window = activeWindow, window.canvasIDs.count > 1, window.window === NSApp.keyWindow,
              let stroke = KeyStroke("cmd+\(digit)"), !keyBindings.menu.values.contains(stroke)
        else { return false }
        selectCanvas(number: digit)
        return true
    }

    /// File ▸ New Canvas (or New Private Canvas): a new canvas next to the one in front.
    @discardableResult
    func newCanvas(isPrivate: Bool = false) -> String {
        let id = makeCanvasID(isPrivate: isPrivate)
        pendingStarts[id] = .blankTab
        add(id)
        return id
    }

    /// File ▸ New Window: a new canvas in a window of its own.
    @discardableResult
    func newWindow(isPrivate: Bool = false) -> String {
        let id = makeCanvasID(isPrivate: isPrivate)
        pendingStarts[id] = .blankTab
        openWindow(with: [id])
        return id
    }

    /// Opens `document` as a new canvas, with each tab's back/forward history. Its private tabs
    /// stay in memory; the rest is written first, so nothing is lost if the canvas never shows.
    @discardableResult
    func newCanvas(with document: CanvasDocument, tabStates: [UUID: Data] = [:], isPrivate: Bool = false) -> String? {
        let id = makeCanvasID(isPrivate: isPrivate)
        if !isPrivate {
            let directory = CanvasLibrary.directory(for: id, in: environment.dataDirectory)
            let storage = DocumentStorage(directory: directory)
            do {
                _ = try storage.save(document.withoutPrivateTabs())
            } catch {
                NSAlert(error: error).runModal()
                return nil
            }
            let states = TabStateStore(directory: storage.sessionDirectory)
            for (tab, data) in tabStates where document.node(tab)?.isPrivate == false { try? states.write(data, for: tab) }
        }
        handedOver[id] = (document, tabStates)
        pendingStarts[id] = .showAll
        add(id)
        return id
    }

    /// Links opened with this app (as the default browser, say) open as tabs of the canvas in front.
    func open(urls: [String]) {
        guard let store = activeStore else {
            pendingURLs += urls
            return
        }
        for url in urls { store.addNode(url: url) }
    }

    /// Opens a page as the only tab of a new canvas ("Open Link in New Canvas").
    func newCanvas(url: String) {
        let size = settings.config.tabs.defaultSize
        var document = CanvasDocument()
        document.nodes = [BrowserNode(frame: CGRect(origin: .zero, size: size), url: url, createdAt: Date())]
        document.activeNodeID = document.nodes[0].id
        newCanvas(with: document)
    }

    /// Moves tabs (taken out of another canvas) into an open canvas. Its tab lights up; the window
    /// in front stays where it is, so several tabs can be sorted into canvases one after another.
    func move(_ document: CanvasDocument, tabStates: [UUID: Data], into id: String) {
        guard let window = window(containing: id) else { return }
        store(for: id).receive(document, tabStates: tabStates)
        window.receivedID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak window] in
            if window?.receivedID == id { window?.receivedID = nil }
        }
    }

    /// File ▸ Close Canvas, or a canvas tab's ×. The window closes with its last canvas.
    func closeCanvas(_ canvasID: String) {
        guard let window = window(containing: canvasID) else { return }
        guard window.canvasIDs.count > 1 else {
            close(window)
            return
        }
        remove(canvasID, from: window)
        canvasClosed(canvasID, othersOpen: true)
        saveLayout()
    }

    /// A canvas tab's Close Other Canvases.
    func closeOtherCanvases(than canvasID: String) {
        guard let window = window(containing: canvasID) else { return }
        select(canvasID, in: window)
        for other in window.canvasIDs where other != canvasID { closeCanvas(other) }
    }

    /// Window ▸ Move Canvas to New Window.
    func moveCanvasToNewWindow(_ canvasID: String) {
        guard let window = window(containing: canvasID), window.canvasIDs.count > 1 else { return }
        remove(canvasID, from: window)
        saveLayout()
        openWindow(with: [canvasID])
    }

    /// Window ▸ Merge All Windows: every canvas joins the front window.
    func mergeAllWindows() {
        guard let target = activeWindow else { return }
        for window in windows where window !== target {
            target.canvasIDs += window.canvasIDs
            window.canvasIDs = []
            close(window)
        }
        updateCanvasBar(target)
        saveLayout()
    }

    /// Dragging a canvas tab: to another place in its bar, or into another window's bar.
    func moveCanvas(_ canvasID: String, to target: BrowserWindow, before other: String?) {
        guard let source = window(containing: canvasID), canvasID != other else { return }
        if source === target {
            target.canvasIDs.removeAll { $0 == canvasID }
        } else {
            remove(canvasID, from: source)
        }
        let index = other.flatMap { target.canvasIDs.firstIndex(of: $0) } ?? target.canvasIDs.count
        target.canvasIDs.insert(canvasID, at: index)
        if source !== target {
            select(canvasID, in: target)
            target.window?.makeKeyAndOrderFront(nil)
            // Its last canvas left: the window goes, without closing anything.
            if source.canvasIDs.isEmpty { close(source) }
        }
        saveLayout()
    }

    /// History ▸ Recently Closed Canvases: back as a tab of the front window.
    func reopen(_ id: String) {
        if let window = window(containing: id) {
            select(id, in: window)
            return
        }
        guard FileManager.default.fileExists(atPath: CanvasLibrary.directory(for: id, in: environment.dataDirectory).path) else {
            library.forget(id)
            saveLibrary()
            return
        }
        add(id)
    }

    func reopenLastClosedCanvas() {
        if let last = library.recentlyClosed.first { reopen(last.id) }
    }

    /// Puts a canvas in the front window, after the one in front, and shows it; with no window,
    /// in a new one.
    private func add(_ canvasID: String) {
        guard let window = activeWindow ?? windows.last else {
            openWindow(with: [canvasID])
            return
        }
        let index = window.canvasIDs.firstIndex(of: window.selectedID).map { $0 + 1 } ?? window.canvasIDs.count
        window.canvasIDs.insert(canvasID, at: index)
        if !Self.isPrivateCanvas(canvasID) { library.opened(canvasID) }
        select(canvasID, in: window)
        window.window?.makeKeyAndOrderFront(nil)
    }

    /// Takes a canvas out of its window's bar; the one to its right (or left) comes to the front.
    private func remove(_ canvasID: String, from window: BrowserWindow) {
        guard let index = window.canvasIDs.firstIndex(of: canvasID) else { return }
        window.canvasIDs.remove(at: index)
        window.tabFrames[canvasID] = nil
        if window.renamingID == canvasID { window.renamingID = nil }
        if window.selectedID == canvasID, !window.canvasIDs.isEmpty {
            select(window.canvasIDs[min(index, window.canvasIDs.count - 1)], in: window)
        }
        updateCanvasBar(window)
    }

    /// A new window on these canvases; it appears once SwiftUI has opened it.
    @discardableResult
    func openWindow(with canvases: [String]) -> BrowserWindow {
        let window = BrowserWindow(id: "window-" + UUID().uuidString, canvasIDs: canvases)
        windowsByID[window.id] = window
        openWindowAction?(window.id)
        return window
    }

    /// Closes a window whose canvases have all gone elsewhere (or, closing it, close with it).
    private func close(_ window: BrowserWindow) {
        if let nsWindow = window.window { nsWindow.close() } else { windowWillClose(window.id) }
    }

    /// A canvas closed for good: keep it for Recently Closed Canvases, or delete it when there is
    /// nothing in it. A private canvas, and its tabs, are just gone.
    private func canvasClosed(_ id: String, othersOpen: Bool) {
        pendingStarts[id] = nil
        let handover = handedOver.removeValue(forKey: id)
        let store = stores.removeValue(forKey: id)
        started.remove(id)
        defer {
            store?.keptCanvas = nil
            endPrivateSessionIfUnused()
        }
        guard !Self.isPrivateCanvas(id) else {
            store?.isClosed = true
            return
        }
        let delete: Bool
        if let store {
            store.saveNow()
            store.isClosed = true
            let doc = store.document
            delete = library.closed(id, name: doc.name, tabCount: doc.nodes.count, isBlank: doc.isBlank, othersOpen: othersOpen)
        } else {
            // Never shown since launch: what the library knows about it is still right.
            let entry = library.entry(id)
            delete = library.closed(id, name: entry?.name ?? handover?.document.name ?? "",
                                    tabCount: entry?.tabCount ?? handover?.document.nodes.count ?? 0,
                                    isBlank: handover?.document.isBlank ?? false, othersOpen: othersOpen)
        }
        if delete { writer.remove(CanvasLibrary.directory(for: id, in: environment.dataDirectory)) }
    }

    private func makeCanvasID(isPrivate: Bool) -> String {
        (isPrivate ? Self.privatePrefix : "") + UUID().uuidString
    }

    // MARK: Dragging tabs onto the canvas bar

    /// The canvas tab (or + button) at a point of the window `canvasID` is in, while tabs are dragged.
    func canvasDropTarget(at point: CGPoint, from canvasID: String) -> CanvasDropTarget? {
        guard let window = window(containing: canvasID), let store = stores[canvasID], store.showsCanvasBar,
              point.y <= store.canvasBarHeight
        else { return nil }
        let target = window.dropTarget(at: point)
        return target == .canvas(canvasID) ? nil : target
    }

    func setDropTarget(_ target: CanvasDropTarget?, from canvasID: String) {
        guard let window = window(containing: canvasID), window.dropTarget != target else { return }
        window.dropTarget = target
    }

    private func saveLayout() {
        guard !isTerminating else { return }
        library.windows = windows.map(\.layout).filter { !$0.canvases.isEmpty }
        saveLibrary()
    }

    private func saveLibrary(synchronously: Bool = false) {
        guard let data = try? library.encoded() else { return }
        writer.write(data, to: CanvasLibrary.fileURL(in: environment.dataDirectory), synchronously: synchronously)
    }
}
