import AppKit
import CanvasCore
import Observation

/// The app's windows. Each window shows one canvas with its own tabs, drawings and files; the
/// settings and the browsing history are shared.
///
/// Closing a window keeps its canvas (History ▸ Recently Closed Windows brings it back) unless
/// nothing in it is worth keeping. The windows open at quit come back at the next launch.
@MainActor
@Observable
final class Browser {
    let environment: AppEnvironment
    let settings: ConfigStore
    let history: SharedHistory
    let passwords: PasswordStore
    /// Which canvases exist and which had a window; the menus list its closed ones.
    private(set) var library: CanvasLibrary
    /// The canvas in the front window; menu commands act on it.
    private(set) var activeCanvasID: String?

    @ObservationIgnored private var stores: [String: CanvasStore] = [:]
    @ObservationIgnored private var started: Set<String> = []
    /// What a brand-new window should do once it is on screen.
    @ObservationIgnored private var pendingStarts: [String: WindowStart] = [:]
    @ObservationIgnored private let launchIDs: [String]
    @ObservationIgnored private var restoredLaunchWindows = false
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private let writer = SaveQueue()
    /// Opens a window on a canvas (SwiftUI's `openWindow`, handed over by the first window).
    @ObservationIgnored var openWindowAction: ((String) -> Void)?
    /// Opens the Passwords window.
    @ObservationIgnored var openPasswordsAction: (() -> Void)?

    enum WindowStart {
        /// A new, empty window: one blank tab with the address field ready, like Safari.
        case blankTab
        /// Tabs moved or opened into the window: show them all.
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
        launchIDs = environment.benchmark != nil || environment.isTesting ? [CanvasLibrary.mainID] : library.openAtLaunch
    }

    /// The canvas the first window shows when no window was restored by the system.
    var launchCanvasID: String { launchIDs.first ?? CanvasLibrary.mainID }

    var activeStore: CanvasStore? { activeCanvasID.flatMap { stores[$0] } }

    /// Shortcuts for the menus when no window is in front.
    var keyBindings: KeyBindings { activeStore?.keyBindings ?? KeyBindings(settings.config.keyboard) }

    func forEachStore(_ body: (CanvasStore) -> Void) { stores.values.forEach(body) }

    /// App menu ▸ Passwords….
    func showPasswords() {
        openPasswordsAction?()
        NSApp.activate()
    }

    /// The store for a window's canvas, loading it the first time.
    func store(for id: String) -> CanvasStore {
        if let store = stores[id] { return store }
        let store = CanvasStore(environment: environment.forCanvas(id), settings: settings, history: history, passwords: passwords)
        store.browser = self
        stores[id] = store
        return store
    }

    // MARK: Window lifecycle

    /// A window is on screen.
    func windowAppeared(_ id: String) {
        let store = store(for: id)
        if started.insert(id).inserted {
            store.startConfig()
            if id == CanvasLibrary.mainID, let request = environment.benchmark { BenchmarkRunner.start(request, store: store) }
        }
        library.opened(id)
        saveLibrary()
        if activeCanvasID == nil || stores[activeCanvasID!] == nil { activeCanvasID = id }

        // A window opened from the menus or a link: a blank tab, or the tabs that moved in.
        if let start = pendingStarts.removeValue(forKey: id) {
            DispatchQueue.main.async {
                switch start {
                case .blankTab: if store.document.nodes.isEmpty { store.newTab() }
                case .showAll: store.zoomToFitAll()
                }
            }
        } else if store.document.nodes.isEmpty, id != CanvasLibrary.mainID {
            DispatchQueue.main.async { if store.document.nodes.isEmpty { store.newTab() } }
        }

        // The rest of the windows that were open at quit.
        if !restoredLaunchWindows {
            restoredLaunchWindows = true
            for other in launchIDs where stores[other] == nil { openWindowAction?(other) }
        }
    }

    func activate(_ id: String) {
        if activeCanvasID != id, stores[id] != nil { activeCanvasID = id }
    }

    /// The window is closing: save its canvas and keep it for Recently Closed Windows, or delete it
    /// when there is nothing in it.
    func windowWillClose(_ id: String) {
        guard !isTerminating, let store = stores[id] else { return }
        store.saveNow()
        store.isClosed = true
        let doc = store.document
        let othersOpen = stores.count > 1
        let delete = library.closed(id, name: doc.name, tabCount: doc.nodes.count, isBlank: doc.isBlank, othersOpen: othersOpen)
        stores.removeValue(forKey: id)
        started.remove(id)
        if activeCanvasID == id { activeCanvasID = nil }
        if delete { writer.remove(CanvasLibrary.directory(for: id, in: environment.dataDirectory)) }
        saveLibrary(synchronously: !othersOpen)
    }

    /// Quitting: windows that close from here on stay open for the next launch.
    func beginTerminating() { isTerminating = true }

    /// Quitting: save every canvas and remember which windows were open.
    func willTerminate() {
        isTerminating = true
        for (id, store) in stores {
            store.saveNow()
            library.describe(id, name: store.document.name, tabCount: store.document.nodes.count)
        }
        history.save(synchronously: true)
        saveLibrary(synchronously: true)
    }

    // MARK: Commands

    /// File ▸ New Window: a new canvas in its own window.
    func newWindow() {
        let id = UUID().uuidString
        pendingStarts[id] = .blankTab
        openWindowAction?(id)
    }

    /// Opens `document` as a new canvas in its own window, with each tab's back/forward history.
    func newWindow(with document: CanvasDocument, tabStates: [UUID: Data] = [:]) {
        let id = UUID().uuidString
        let directory = CanvasLibrary.directory(for: id, in: environment.dataDirectory)
        let storage = DocumentStorage(directory: directory)
        do {
            _ = try storage.save(document)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let states = TabStateStore(directory: storage.sessionDirectory)
        for (tab, data) in tabStates { try? states.write(data, for: tab) }
        pendingStarts[id] = .showAll
        openWindowAction?(id)
    }

    /// Opens a page as the only tab of a new window ("Open Link in New Window").
    func newWindow(url: String) {
        let size = settings.config.tabs.defaultSize
        var document = CanvasDocument()
        document.nodes = [BrowserNode(frame: CGRect(origin: .zero, size: size), url: url, createdAt: Date())]
        document.activeNodeID = document.nodes[0].id
        newWindow(with: document)
    }

    /// Brings back a canvas whose window was closed.
    func reopen(_ id: String) {
        guard FileManager.default.fileExists(atPath: CanvasLibrary.directory(for: id, in: environment.dataDirectory).path) else {
            library.forget(id)
            saveLibrary()
            return
        }
        openWindowAction?(id)
    }

    func reopenLastClosedWindow() {
        if let last = library.recentlyClosed.first { reopen(last.id) }
    }

    private func saveLibrary(synchronously: Bool = false) {
        guard let data = try? library.encoded() else { return }
        writer.write(data, to: CanvasLibrary.fileURL(in: environment.dataDirectory), synchronously: synchronously)
    }
}
