import AppKit
import CanvasCore
import Observation
import WebKit
import UniformTypeIdentifiers

/// The single source of truth for the canvas: tabs, annotations, camera, selection and tools.
/// The AppKit `CanvasView` renders it; the SwiftUI chrome edits it.
@MainActor
@Observable
final class CanvasStore {
    var document: CanvasDocument {
        didSet {
            revision &+= 1
            // Cheap when unchanged: arrays sharing storage compare by identity.
            if oldValue.annotations != document.annotations { annotationRevision &+= 1 }
            let canReopen = !document.closedTabs.isEmpty
            if canReopen != canReopenClosedTab { canReopenClosedTab = canReopen }
            if TreeStructure.differs(oldValue.nodes, document.nodes) { structureCache = nil }
            if oldValue.groups != document.groups { groupIndexCache = nil }
            if !selection.isEmpty { refreshSelectionSummary() }
        }
    }

    var camera: Camera {
        didSet {
            canvas?.cameraDidChange()
            updateMinimapNeeded()
            scheduleSave()
        }
    }

    var selection: Set<UUID> = [] {
        didSet {
            guard selection != oldValue else { return }
            refreshSelectionSummary()
            canvas?.selectionDidChange()
        }
    }

    var tool: Tool = .select {
        didSet { canvas?.toolDidChange() }
    }

    var toolLocked = false
    /// Style applied to newly drawn annotations.
    var style = AnnotationStyle()
    var showGrid = true { didSet { canvas?.setNeedsRedraw() } }
    var snapToGrid = false
    /// Change it with `setMinimapShown`, which remembers the choice.
    var showMinimap = true
    /// The toolbar shrunk to a small button. Change it with `setToolbarCollapsed`, which remembers it.
    var toolbarCollapsed = false
    var showingHelp = false
    var showingSwitcher = false
    /// Keys typed into Find Tab before its field had focus.
    var switcherTypeAhead = ""
    /// Find in page: open while set.
    var findBar: FindBarState?
    var viewSize: CGSize = .zero
    /// The tab the user last interacted with; target of navigation commands.
    var activeNodeID: UUID? {
        didSet {
            guard activeNodeID != oldValue else { return }
            canvas?.setNeedsRedraw()
            if let id = activeNodeID {
                tabTrail.visit(id)
                if !restoringActiveTab { setUnread(false, [id]) }
            }
            // Their ‹ and › buttons may now lead to another tab.
            for id in [oldValue, activeNodeID].compactMap(\.self) { canvas?.nodeViews[id]?.refreshBackForward() }
        }
    }
    /// Set while the tab you were on comes back (see `restoreActiveTab`): that isn't reading it.
    @ObservationIgnored private var restoringActiveTab = false

    /// Brings back the tab you were on when a canvas opens, is replaced or receives tabs. It
    /// stays unread if it was: only going to a tab reads it.
    func restoreActiveTab(_ id: UUID?) {
        restoringActiveTab = true
        defer { restoringActiveTab = false }
        activeNodeID = id
    }

    /// The tabs you went to, for Back and Forward across tabs (see CanvasStore+BackForward).
    @ObservationIgnored var tabTrail = TabTrail()
    /// The tab filling the window in focus mode (see CanvasStore+Focus), or nil on the canvas.
    internal(set) var focusModeTabID: UUID?
    /// A child just opened in the background while in focus mode, briefly highlighted in the tree bar.
    var focusBarHighlight: UUID?
    /// The tab last shown in each tree (by its first tab), to go back to when switching trees.
    @ObservationIgnored var lastTabInTree: [UUID: UUID] = [:]
    /// Height of the focus mode bar (the window's title bar) and the room the traffic lights need.
    var focusBarHeight: CGFloat = 32
    /// The window shows its canvas bar (more than one canvas, or always), in the title bar row.
    private(set) var showsCanvasBar = false
    /// The canvas bar takes the title bar row; the focus bar and the toolbar go below it.
    var canvasBarHeight: CGFloat { showsCanvasBar ? focusBarHeight : 0 }
    var focusBarLeadingInset: CGFloat = 80
    @ObservationIgnored var preFocusCamera: Camera?
    @ObservationIgnored var pendingPeek: DispatchWorkItem?
    /// Banners shown at the top of the window (recovered canvas, config problems, save errors).
    var notices: [Notice] = []
    /// "Save this password?" after you sign in on a page.
    var passwordPrompt: PasswordPrompt?
    /// Selected drawings, kept separately so the chrome doesn't re-render on every tab move.
    private(set) var selectedAnnotationCount = 0
    /// Frame-time statistics shown by the performance HUD.
    var stats = RenderStats()
    /// Shortcuts parsed from the config.
    private(set) var keyBindings = KeyBindings(AppConfig.default.keyboard)

    @ObservationIgnored weak var canvas: CanvasView?
    /// The canvas's view, kept while the canvas is open: switching to another canvas in the window
    /// takes it off screen but keeps its pages.
    @ObservationIgnored var keptCanvas: CanvasView?
    /// Waiting for the canvas to be on screen with a size (see `whenOnScreen`).
    @ObservationIgnored private var afterLayout: [@MainActor () -> Void] = []
    @ObservationIgnored weak var minimap: MinimapNSView?
    /// With `minimap.visibility: "auto"`: whether anything lies outside the window.
    private(set) var minimapNeeded = false
    @ObservationIgnored let settings: ConfigStore
    @ObservationIgnored let storage: DocumentStorage
    @ObservationIgnored let tabStates: TabStateStore
    @ObservationIgnored let environment: AppEnvironment
    @ObservationIgnored private let saveQueue = SaveQueue()
    @ObservationIgnored private var saveScheduled = false
    @ObservationIgnored private var structureCache: TreeStructure?
    /// Bumped whenever the document or config changes, so views can cache what they draw from them.
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored var groupIndexCache: GroupIndex?
    @ObservationIgnored var groupLayoutCache: (revision: Int, layout: GroupLayout)?
    @ObservationIgnored var edgeRoutesCache: (revision: Int, routes: [UUID: EdgeRoute])?
    @ObservationIgnored var pageText = PageTextIndex()
    @ObservationIgnored var pageTextSave: DispatchWorkItem?
    @ObservationIgnored var pageTextDirty = false
    @ObservationIgnored var lastFindQuery = ""
    @ObservationIgnored let sharedHistory: SharedHistory
    /// Saved passwords, shared by every window.
    @ObservationIgnored let passwords: PasswordStore
    /// The app's windows; nil in tests that make a store on its own.
    @ObservationIgnored weak var browser: Browser?
    /// Open tabs and history prepared for the address field being edited.
    @ObservationIgnored var addressIndexCache: (key: AddressIndexKey, index: AddressIndex)?
    /// Bumped when drawings (or the config) change.
    @ObservationIgnored private(set) var annotationRevision = 0
    /// Menus read this rather than the document, so they don't rebuild on every change.
    private(set) var canReopenClosedTab = false
    /// What to call this canvas in the window title and menus (see `CanvasDocument.name`).
    private(set) var canvasName = ""
    /// The window is gone: nothing more is written, so a deleted canvas stays deleted.
    @ObservationIgnored var isClosed = false
    /// A private canvas: all its tabs are private, and it never touches the disk.
    let isPrivateCanvas: Bool
    /// Private tabs' back/forward lists, kept in memory only.
    @ObservationIgnored private var privateTabStates: [UUID: Data] = [:]
    /// Cookies and storage for a store without a browser (tests).
    @ObservationIgnored private var ownPrivateDataStore: WKWebsiteDataStore?
    var canvasID: String { environment.canvasID }
    /// Newest first; refreshed after a backup is written, not on every menu build.
    private(set) var backups: [DocumentStorage.Backup] = []

    var config: AppConfig { settings.config }
    var gridSize: CGFloat { config.grid.size }
    var zoomRange: ClosedRange<CGFloat> { config.camera.minZoom ... max(config.camera.maxZoom, config.camera.minZoom) }

    /// - Parameters:
    ///   - isPrivate: a private canvas: every tab in it is private, and nothing of it is ever written.
    ///   - startingWith: tabs handed over from another canvas, instead of what is on disk.
    init(environment: AppEnvironment = .current, settings: ConfigStore? = nil, history: SharedHistory? = nil,
         passwords: PasswordStore? = nil, isPrivate: Bool = false, startingWith handedOver: CanvasDocument? = nil) {
        self.environment = environment
        isPrivateCanvas = isPrivate
        let settings = settings ?? ConfigStore(fileURL: environment.configURL)
        self.settings = settings
        sharedHistory = history ?? SharedHistory(directory: environment.dataDirectory, settings: settings)
        self.passwords = passwords ?? PasswordStore(environment: environment, settings: settings)
        let config = settings.config
        let storage = DocumentStorage(directory: environment.canvasDirectory,
                                      backupInterval: config.persistence.backupInterval,
                                      keepRecent: config.persistence.keepRecentBackups,
                                      keepDaily: config.persistence.keepDailyBackups)
        self.storage = storage
        tabStates = TabStateStore(directory: storage.sessionDirectory)

        var startNotices: [Notice] = []
        var loaded: CanvasDocument
        if isPrivate || handedOver != nil {
            loaded = handedOver ?? CanvasDocument()
            if isPrivate { for i in loaded.nodes.indices { loaded.nodes[i].isPrivate = true } }
        } else {
            switch storage.load() {
            case let .loaded(doc):
                loaded = doc
            case .fresh:
                // A new window starts empty; only the very first canvas gets the welcome tab.
                loaded = environment.canvasID == CanvasLibrary.mainID ? Self.welcomeDocument() : CanvasDocument()
            case let .recovered(doc, backup, damaged):
                loaded = doc
                let when = (storage.backups().first { $0.url == backup }?.date ?? Date()).formatted(date: .abbreviated, time: .shortened)
                startNotices.append(Notice(kind: .warning, title: "Restored your canvas from a backup",
                                           message: damaged == nil ? "The canvas file was missing, so the snapshot from \(when) was loaded."
                                               : "The canvas file couldn't be read, so the snapshot from \(when) was loaded. The damaged file was kept.",
                                           action: damaged.map { .reveal($0) }))
            case let .unrecoverable(damaged):
                loaded = Self.welcomeDocument()
                startNotices.append(Notice(kind: .error, title: "Couldn't read your canvas",
                                           message: "The file is damaged and there is no backup yet. It was kept, so nothing is lost.",
                                           action: damaged.map { .reveal($0) }))
            }
        }
        document = loaded
        camera = loaded.camera
        restoreActiveTab(loaded.activeNodeID)
        if let focused = loaded.focusModeTabID, loaded.nodes.contains(where: { $0.id == focused }) {
            focusModeTabID = focused
            preFocusCamera = loaded.camera
        }
        canReopenClosedTab = !loaded.closedTabs.isEmpty
        canvasName = loaded.name
        backups = storage.backups()
        notices = startNotices
        applyConfigDefaults(config)
        let keep = Set(loaded.nodes.map(\.id) + loaded.closedTabs.flatMap { $0.nodes.map(\.id) })
        let states = tabStates
        if !isPrivate { DispatchQueue.global(qos: .utility).async { states.prune(keeping: keep) } }
        loadPageText()
    }

    // MARK: Config

    /// Loads and starts watching the config file. Call once the UI exists.
    func startConfig() {
        settings.onChange { [weak self] old, new in self?.configDidChange(from: old, to: new) }
        settings.start(watch: !environment.isTesting && environment.benchmark == nil)
        configDidChange(from: .default, to: config)
        if !config.focusMode.restoreOnLaunch || environment.benchmark != nil { exitFocusMode(animated: false) }
    }

    func configDidChange(from old: AppConfig, to new: AppConfig) {
        revision &+= 1
        if !new.browser.indexPageText, !pageText.isEmpty || old.browser.indexPageText { forgetPageText() }
        if !new.browser.keepHistory, !history.isEmpty || old.browser.keepHistory { forgetHistory() }
        annotationRevision &+= 1
        Theme.apply(new)
        let bindings = KeyBindings(new.keyboard)
        if bindings != keyBindings { keyBindings = bindings }
        if old.drawing != new.drawing { style = new.drawing.defaultStyle; toolLocked = new.drawing.keepToolActive }
        if old.grid.style != new.grid.style { showGrid = new.grid.style != .none }
        if old.snapping.snapToGrid != new.snapping.snapToGrid { snapToGrid = new.snapping.snapToGrid }
        if old.minimap.visibility != new.minimap.visibility { showMinimap = new.minimap.visibility != .never && minimapChoice }
        structureCache = nil
        if !zoomRange.contains(camera.zoom) {
            var c = camera
            c.setZoom(camera.zoom, anchor: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), range: zoomRange)
            camera = c
        }
        updateNotices(for: settings.issues)
        canvas?.applyConfig()
    }

    private func applyConfigDefaults(_ config: AppConfig) {
        keyBindings = KeyBindings(config.keyboard)
        style = config.drawing.defaultStyle
        toolLocked = config.drawing.keepToolActive
        showGrid = config.grid.style != .none
        snapToGrid = config.snapping.snapToGrid
        showMinimap = config.minimap.visibility != .never && minimapChoice
        toolbarCollapsed = remembered(Self.collapseToolbarKey) ?? false
    }

    // MARK: Minimap and toolbar

    private static let minimapKey = "showMinimap"
    private static let collapseToolbarKey = "collapseToolbar"
    private var remembersChoices: Bool { !environment.isTesting && environment.benchmark == nil }

    /// A choice kept across launches; nil until you make it (and always in tests).
    private func remembered(_ key: String) -> Bool? {
        guard remembersChoices, UserDefaults.standard.object(forKey: key) != nil else { return nil }
        return UserDefaults.standard.bool(forKey: key)
    }

    /// Whether you last showed or hid the minimap (shown until you hide it).
    private var minimapChoice: Bool { remembered(Self.minimapKey) ?? true }

    /// Where the floating toolbar ends, from the top of the window (0 without one).
    /// The toolbar is 44 points tall, 32 minimized, 10 points below the top.
    var toolbarBottom: CGFloat {
        guard config.appearance.showToolbar else { return canvasBarHeight }
        return canvasBarHeight + (toolbarCollapsed ? 42 : 54)
    }

    /// Minimizes the toolbar to a small button, or brings it back, in every window and at the next launch.
    func setToolbarCollapsed(_ collapsed: Bool) {
        toolbarCollapsed = collapsed
        guard remembersChoices else { return }
        UserDefaults.standard.set(collapsed, forKey: Self.collapseToolbarKey)
        browser?.forEachStore { if $0.toolbarCollapsed != collapsed { $0.toolbarCollapsed = collapsed } }
    }

    /// Shows or hides the minimap in every window, and keeps it that way at the next launch.
    /// `minimap.visibility: "never"` in the config hides it regardless.
    func setMinimapShown(_ shown: Bool) {
        let shown = shown && config.minimap.visibility != .never
        showMinimap = shown
        guard remembersChoices else { return }
        UserDefaults.standard.set(shown, forKey: Self.minimapKey)
        browser?.forEachStore { if $0.showMinimap != shown { $0.showMinimap = shown } }
    }

    func updateNotices(for issues: [ConfigIssue]) {
        notices.removeAll { $0.source == .config }
        guard !issues.isEmpty else { return }
        let hasErrors = issues.contains { $0.severity == .error }
        let message = issues.prefix(4).map(\.description).joined(separator: "\n") + (issues.count > 4 ? "\n…and \(issues.count - 4) more" : "")
        notices.append(Notice(kind: hasErrors ? .error : .warning,
                              title: hasErrors ? "Config not applied: the last good settings are still active" : "Config loaded with warnings",
                              message: message, action: .openConfig, source: .config))
    }

    func dismiss(_ notice: Notice) { notices.removeAll { $0.id == notice.id } }

    func updateMinimapNeeded() {
        guard config.minimap.visibility == .auto, viewSize.width > 0 else { return }
        let visible = camera.visibleWorldRect(viewSize: viewSize)
        let needed = contentBounds.map { !visible.contains($0) } ?? false
        if needed != minimapNeeded { minimapNeeded = needed }
    }

    // MARK: Lookup

    func node(_ id: UUID) -> BrowserNode? { document.node(id) }
    func annotation(_ id: UUID) -> Annotation? { document.annotation(id) }

    var selectedNodeIDs: [UUID] { document.nodes.map(\.id).filter(selection.contains) }
    var selectedAnnotations: [Annotation] { document.annotations.filter { selection.contains($0.id) } }

    private func refreshSelectionSummary() {
        let count = selection.isEmpty ? 0 : document.annotations.reduce(0) { $0 + (selection.contains($1.id) ? 1 : 0) }
        if count != selectedAnnotationCount { selectedAnnotationCount = count }
    }

    /// Tree facts that only change when tabs are added, removed, re-parented or collapsed.
    var structure: TreeStructure {
        if let cached = structureCache { return cached }
        let built = TreeStructure(document: document, palette: config.edges.treePalette)
        structureCache = built
        return built
    }

    /// The tab that navigation commands (back, reload, …) act on.
    var targetNodeID: UUID? {
        if selectedNodeIDs.count == 1 { return selectedNodeIDs[0] }
        if let active = activeNodeID, node(active) != nil { return active }
        return nil
    }

    func bounds(of id: UUID) -> CGRect? {
        node(id)?.frame ?? annotation(id)?.bounds
    }

    // MARK: Undoable mutations

    private var undoManager: UndoManager? { canvas?.window?.undoManager }

    /// Applies `change` to the document as one undoable step.
    func perform(_ actionName: String, _ change: (inout CanvasDocument) -> Void) {
        let before = document
        var doc = document
        change(&doc)
        // Drawings go where their tabs went.
        if attachesDrawings { doc.followTabs(from: before) }
        document = doc
        commit(actionName, from: before)
    }

    /// Registers an undo step for a change that was already applied (e.g. after a drag).
    func commit(_ actionName: String, from before: CanvasDocument) {
        guard before != document else { return }
        registerUndo(restoring: before, actionName: actionName)
        documentDidChange()
    }

    private func registerUndo(restoring snapshot: CanvasDocument, actionName: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                let current = store.document
                // What you have read since stays read (and what you marked unread, unread).
                var restored = snapshot
                restored.keepReadState(of: current)
                store.document = restored
                store.registerUndo(restoring: current, actionName: actionName)
                store.selection = store.selection.filter { store.bounds(of: $0) != nil }
                store.documentDidChange()
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Call after any document change so the canvas re-syncs and the change is saved.
    func documentDidChange() {
        canvas?.syncNodes()
        updateMinimapNeeded()
        scheduleSave()
        let name = document.name
        if name != canvasName { canvasName = name }
    }

    // MARK: Tabs

    @discardableResult
    func addNode(url: String, parent: UUID? = nil, frame: CGRect? = nil, select: Bool = true, isPrivate makePrivate: Bool = false) -> UUID {
        if let parent, node(parent) != nil, frame == nil {
            return openChild(of: parent, url: url, focus: select ? .reveal : .background) ?? parent
        }
        let size = config.tabs.defaultSize
        let target: CGRect
        if let frame {
            target = frame
        } else {
            let center = camera.worldCenter(viewSize: viewSize)
            let preferred = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
            target = document.freeFrame(near: preferred, spacing: config.layout.siblingGap / 2)
        }
        let isPrivate = makePrivate || isPrivateCanvas || parent.map(isPrivate) == true
        let node = BrowserNode(parentID: parent, frame: target, url: url, pageZoom: config.tabs.defaultPageZoom, createdAt: Date(),
                               isPrivate: isPrivate)
        perform("New Tab") { doc in
            if let parent, let index = doc.nodeIndex(parent) { doc.nodes[index].isCollapsed = false }
            doc.nodes.append(node)
        }
        if select {
            selection = [node.id]
            activeNodeID = node.id
        }
        return node.id
    }

    /// Creates an empty tab in the middle of the screen and focuses its address field.
    /// File ▸ New Tab, or New Private Tab.
    func newTab(isPrivate: Bool = false) {
        tool = .select
        let id = addNode(url: config.browser.newTabURL, isPrivate: isPrivate)
        if focusModeTabID != nil {
            focusModeOpened(id, parent: nil, background: false)
        } else {
            focusNode(id)
        }
        canvas?.focusAddressField(of: id)
    }

    var spawnPlanner: SpawnPlanner { SpawnPlanner(spawn: config.spawn, layout: config.layout) }

    /// Opens `url` as a child of `parent` (⌘-clicked links, target=_blank, New Child Tab).
    /// Placement, auto-layout, animation and camera behaviour come from the `spawn` settings.
    @discardableResult
    func openChild(of parentID: UUID, url: String, focus: SpawnFocus, at frame: CGRect? = nil, isPrivate makePrivate: Bool = false) -> UUID? {
        guard let parent = node(parentID) else { return nil }
        let planner = spawnPlanner
        let size = frame?.size ?? planner.childSize(parent: parent.frame, defaultSize: config.tabs.defaultSize)
        // Unread until it becomes the tab you're on, which for a tab opened in front is right away.
        var child = BrowserNode(parentID: parentID, frame: frame ?? planner.frame(forChildOf: parentID, size: size, in: document),
                                url: url, pageZoom: parent.pageZoom, createdAt: Date(), isPrivate: makePrivate || isPrivate(parentID),
                                isUnread: true)

        var layoutTargets: [UUID: CGRect] = [:]
        if config.spawn.autoLayout != .off, frame == nil {
            var preview = document
            if let i = preview.nodeIndex(parentID) { preview.nodes[i].isCollapsed = false }
            preview.nodes.append(child)
            let roots: Set<UUID>? = config.spawn.autoLayout == .tree ? [preview.index.root(of: parentID)] : nil
            layoutTargets = config.layout.treeLayout.layout(preview, roots: roots)
            if let target = layoutTargets.removeValue(forKey: child.id) { child.frame = target }
        }

        let oldFrames = Dictionary(layoutTargets.keys.compactMap { id in node(id).map { (id, $0.frame) } }, uniquingKeysWith: { a, _ in a })
        let newChild = child
        let joinGroup = config.groups.childrenJoinParentGroup ? groupIndex.parent[parentID] : nil
        perform("Open Link") { doc in
            if let i = doc.nodeIndex(parentID) { doc.nodes[i].isCollapsed = false }
            for (id, target) in layoutTargets { if let i = doc.nodeIndex(id) { doc.nodes[i].frame = target } }
            doc.nodes.append(newChild)
            if let joinGroup, let g = doc.groups.firstIndex(where: { $0.id == joinGroup }) { doc.groups[g].members.append(newChild.id) }
        }

        if !oldFrames.isEmpty { canvas?.animateFrames(from: oldFrames, duration: config.layout.animationDuration) }
        if config.spawn.animate {
            canvas?.animateSpawn(child.id, from: planner.origin(forChildFrame: child.frame, parent: parent.frame),
                                 duration: config.spawn.animationDuration)
        }
        if focusModeTabID != nil {
            focusModeOpened(child.id, parent: parentID, background: focus == .background)
            return child.id
        }
        switch focus {
        case .background:
            break
        case .reveal:
            selection = [child.id]
            activeNodeID = child.id
            revealNode(child.id)
        case .focus:
            focusNode(child.id)
        }
        return child.id
    }

    /// New empty child tab with the address field focused.
    func newChildTab(of parentID: UUID? = nil) {
        guard let parent = parentID ?? targetNodeID else { return newTab() }
        tool = .select
        guard let id = openChild(of: parent, url: config.browser.newTabURL, focus: .reveal) else { return }
        canvas?.focusAddressField(of: id)
    }

    /// Closes tabs. With `remember` false (moved to another window) they are not offered by
    /// Reopen Last Closed Tab.
    func closeNodes(_ ids: Set<UUID>, includingDescendants: Bool = false, remember: Bool = true) {
        guard !ids.isEmpty else { return }
        var doomed = ids
        if includingDescendants {
            let index = document.index
            for id in ids { doomed.formUnion(index.descendants(of: id)) }
        }
        canvas?.saveTabStates(for: doomed)
        // Closing the focused tab goes back to the nearest open parent, like closing a popup.
        let focusFallback = focusModeTabID.flatMap { focused in
            doomed.contains(focused) ? .some(document.ancestors(of: focused).first { !doomed.contains($0) }) : nil
        }
        let limit = remember ? config.persistence.rememberClosedTabs : 0
        let action = remember ? (doomed.count == 1 ? "Close Tab" : "Close Tabs") : "Move to Canvas"
        let closesPrivateTabs = doomed.contains(where: isPrivate)
        perform(action) { $0.close(doomed, remember: limit) }
        for id in doomed { privateTabStates[id] = nil }
        if closesPrivateTabs { browser?.endPrivateSessionIfUnused() }
        selection.subtract(doomed)
        if let active = activeNodeID, doomed.contains(active) { activeNodeID = nil }
        if let focusFallback {
            if let parent = focusFallback { switchFocusMode(to: parent) } else { exitFocusMode(animated: false) }
        }
    }

    /// Brings back the most recently closed tab (with its history and children).
    func reopenClosedTab() {
        guard !document.closedTabs.isEmpty else { NSSound.beep(); return }
        var restored: [UUID] = []
        perform("Reopen Closed Tab") { restored = $0.reopenLastClosed() }
        guard let first = restored.first else { return }
        selection = Set(restored)
        activeNodeID = first
        revealNode(first)
    }

    func toggleCollapsed(_ id: UUID) {
        guard document.hasChildren(id) else { return }
        perform("Collapse Tab") { doc in
            if let i = doc.nodeIndex(id) { doc.nodes[i].isCollapsed.toggle() }
        }
        selection.subtract(document.descendants(of: id))
    }

    func selectSubtree(of id: UUID) {
        let visible = structure.visibleIDs
        selection = Set([id] + document.descendants(of: id).filter(visible.contains))
    }

    /// Makes `child` (and its subtree) a child of `parent`, or a separate tree when nil. Refuses cycles.
    @discardableResult
    func connect(_ child: UUID, to parent: UUID?) -> Bool {
        guard document.canReparent(child, to: parent), node(child)?.parentID != parent else {
            NSSound.beep()
            return false
        }
        perform(parent == nil ? "Detach Tab" : "Connect Tabs") { doc in
            doc.reparent(child, to: parent)
            if let parent, let i = doc.nodeIndex(parent) { doc.nodes[i].isCollapsed = false }
        }
        return true
    }

    /// Colors a tab (on a root tab this also colors its tree's edges).
    func setColor(_ ids: [UUID], color: String?) {
        perform("Change Color") { doc in
            for id in ids { if let i = doc.nodeIndex(id) { doc.nodes[i].color = color } }
        }
        structureCache = nil
    }

    /// Live metadata coming from the web view. Not undoable.
    func updateNodeMetadata(_ id: UUID, url: String?, title: String?) {
        guard let i = document.nodeIndex(id) else { return }
        var changed = false
        if let url, document.nodes[i].url != url { document.nodes[i].url = url; changed = true }
        if let title, document.nodes[i].title != title { document.nodes[i].title = title; changed = true }
        guard changed else { return }
        canvas?.setNeedsRedraw()
        scheduleSave()
        if title != nil, document.nodes[i].parentID == nil {
            let name = document.name
            if name != canvasName { canvasName = name }
        }
    }

    func setPageZoom(_ id: UUID, _ zoom: CGFloat) {
        guard let i = document.nodeIndex(id) else { return }
        document.nodes[i].pageZoom = clamp(zoom, 0.3, 4)
        canvas?.nodeViews[id]?.applyPageZoom(document.nodes[i].pageZoom)
        scheduleSave()
    }

    // MARK: Keyboard navigation of the tree

    enum ScreenDirection { case left, right, up, down }

    /// One step along the tree.
    enum TreeStep { case parent, child, previousSibling, nextSibling }

    /// Moves the selection along the tree the way it looks on screen (⌥ + arrows on the canvas):
    /// towards the parent, into the children or to a sibling, depending on the layout direction.
    func navigate(_ direction: ScreenDirection) {
        let growth = config.layout.direction
        let towardsChildren: ScreenDirection = switch growth { case .right: .right; case .left: .left; case .down: .down; case .up: .up }
        let towardsParent: ScreenDirection = switch growth { case .right: .left; case .left: .right; case .down: .up; case .up: .down }
        let step: TreeStep = if direction == towardsParent { .parent }
            else if direction == towardsChildren { .child }
            else if direction == .down || direction == .right { .nextSibling }
            else { .previousSibling }
        go(step)
    }

    /// Tab ▸ Go to Parent / Child / Sibling (⌥⌘ + arrows), on the canvas and in focus mode.
    func go(_ step: TreeStep) {
        let visible = structure.visibleIDs
        guard let current = focusModeTabID ?? targetNodeID ?? document.index.roots.first(where: { visible.contains($0.id) })?.id else { return }
        guard let target = tab(step, from: current) else { NSSound.beep(); return }
        if focusModeTabID != nil { return switchFocusMode(to: target) }
        selection = [target]
        activeNodeID = target
        canvas?.bringToFront(target)
        revealNode(target)
    }

    /// The parent, the child most in line with the tab, or the sibling before or after it (siblings
    /// in the order they appear on screen). Only tabs that are showing.
    func tab(_ step: TreeStep, from current: UUID) -> UUID? {
        let index = document.index
        let visible = structure.visibleIDs
        guard let currentFrame = node(current)?.frame else { return nil }
        let growth = config.layout.direction
        let vertical = growth == .down || growth == .up
        // Cross-axis position: siblings are ordered along it.
        func cross(_ rect: CGRect) -> CGFloat { vertical ? rect.midX : rect.midY }
        switch step {
        case .parent:
            return index.parent(of: current)
        case .child:
            return index.children(of: current).filter { visible.contains($0.id) }
                .min { abs(cross($0.frame) - cross(currentFrame)) < abs(cross($1.frame) - cross(currentFrame)) }?.id
        case .previousSibling, .nextSibling:
            let siblings = (index.parent(of: current).map { index.children(of: $0) } ?? index.roots)
                .filter { visible.contains($0.id) }
                .sorted { cross($0.frame) < cross($1.frame) }
            guard let i = siblings.firstIndex(where: { $0.id == current }) else { return nil }
            let j = i + (step == .nextSibling ? 1 : -1)
            return siblings.indices.contains(j) ? siblings[j].id : nil
        }
    }

    /// A tab's parent and children, then its siblings: where Search Tabs starts before you type.
    func relatives(of id: UUID?) -> [(id: UUID, relation: Relation)] {
        guard let id, node(id) != nil else { return [] }
        let index = document.index
        let growth = config.layout.direction
        let vertical = growth == .down || growth == .up
        func order(_ nodes: [BrowserNode]) -> [BrowserNode] { nodes.sorted { vertical ? $0.frame.midX < $1.frame.midX : $0.frame.midY < $1.frame.midY } }
        var result: [(UUID, Relation)] = []
        if let parent = index.parent(of: id) {
            result.append((parent, .parent))
            result += order(index.children(of: parent)).filter { $0.id != id }.map { ($0.id, .sibling) }
        }
        let children = order(index.children(of: id)).map { ($0.id, Relation.child) }
        let parentCount = result.isEmpty ? 0 : 1
        result.insert(contentsOf: children, at: parentCount)
        return result
    }

    enum Relation { case parent, child, sibling }

    // MARK: Annotations

    /// New drawings look the same on screen whatever the zoom: 2pt drawn at 50% becomes 4pt in the world.
    var newAnnotationScale: CGFloat { config.drawing.scaleWithZoom ? clamp(1 / camera.zoom, 0.25, 12) : 1 }

    func addAnnotation(_ annotation: Annotation, select: Bool = true) {
        perform("Add \(annotation.kind.rawValue.capitalized)") { doc in
            doc.annotations.append(annotation)
            attachDrawings([annotation.id], in: &doc)
        }
        if select { selection = [annotation.id] }
    }

    /// Changes the current style and applies the same change to every selected annotation.
    func updateStyle(_ change: (inout AnnotationStyle) -> Void) {
        change(&style)
        let ids = Set(selectedAnnotations.map(\.id))
        guard !ids.isEmpty else { return }
        perform("Change Style") { doc in
            for i in doc.annotations.indices where ids.contains(doc.annotations[i].id) {
                change(&doc.annotations[i].style)
                if doc.annotations[i].kind == .text { doc.annotations[i].rect.size = TextMetrics.size(of: doc.annotations[i]) }
            }
        }
    }

    func setLayer(_ layer: AnnotationLayer) {
        let ids = Set(selectedAnnotations.map(\.id))
        guard !ids.isEmpty else { return }
        perform(layer == .front ? "Bring to Front" : "Send to Back") { doc in
            let moved = doc.annotations.filter { ids.contains($0.id) }.map { var a = $0; a.layer = layer; return a }
            doc.annotations.removeAll { ids.contains($0.id) }
            if layer == .front { doc.annotations.append(contentsOf: moved) } else { doc.annotations.insert(contentsOf: moved, at: 0) }
        }
    }

    // MARK: Selection-wide commands

    func selectAll() {
        selection = structure.visibleIDs.union(document.annotations.filter(isShown).map(\.id))
    }

    func deleteSelection() {
        let nodeIDs = Set(selectedNodeIDs)
        let annotationIDs = Set(selectedAnnotations.map(\.id))
        // Deleting a group removes the group, not what is in it.
        let groupIDs = selection.filter { groupIndex.byID[$0] != nil }
        if nodeIDs.isEmpty, annotationIDs.isEmpty, !groupIDs.isEmpty {
            perform("Ungroup") { doc in groupIDs.forEach { doc.ungroup($0) } }
            selection = []
            return
        }
        guard !nodeIDs.isEmpty || !annotationIDs.isEmpty else { return }
        canvas?.saveTabStates(for: nodeIDs)
        let limit = config.persistence.rememberClosedTabs
        perform("Delete") { doc in
            doc.close(nodeIDs, remember: limit)
            doc.annotations.removeAll { annotationIDs.contains($0.id) }
            doc.pruneGroups()
        }
        selection = []
    }

    func duplicateSelection() {
        let offset = CGPoint(x: 32, y: 32)
        var newIDs: Set<UUID> = []
        let gap = config.layout.siblingGap
        // A duplicated tab brings its own drawings.
        let selected = selection.union(drawingsBelonging(to: Set(selectedNodeIDs)).map(\.id))
        perform("Duplicate") { doc in
            var copies: [UUID: (id: UUID, from: CGRect, to: CGRect)] = [:]
            for node in doc.nodes where selected.contains(node.id) {
                let preferred = node.frame.translated(by: CGPoint(x: 0, y: node.frame.height + gap))
                let copy = BrowserNode(parentID: node.parentID, frame: doc.freeFrame(near: preferred, spacing: gap),
                                       url: node.url, title: node.title, pageZoom: node.pageZoom, createdAt: Date(),
                                       isPrivate: node.isPrivate || isPrivateCanvas)
                doc.nodes.append(copy)
                newIDs.insert(copy.id)
                copies[node.id] = (copy.id, node.frame, copy.frame)
            }
            var loose: Set<UUID> = []
            for annotation in doc.annotations where selected.contains(annotation.id) {
                var copy = annotation
                if !annotation.tabIDs.isEmpty, annotation.tabIDs.allSatisfy({ copies[$0] != nil }) {
                    // Beside the copy of its tab, as it was beside the tab.
                    let start = annotation.tabID.flatMap { copies[$0] }, end = annotation.endTabID.flatMap { copies[$0] }
                    copy = annotation.following(start: start.map { ($0.from, $0.to) }, end: end.map { ($0.from, $0.to) })
                    copy.tabID = start?.id
                    copy.endTabID = end?.id
                } else {
                    copy.translate(by: offset)
                }
                copy.id = UUID()
                copy.seed = UInt64.random(in: 1 ... UInt64.max)
                if copy.tabID == nil { loose.insert(copy.id) }
                doc.annotations.append(copy)
                newIDs.insert(copy.id)
            }
            attachDrawings(loose, in: &doc)
        }
        if !newIDs.isEmpty { selection = newIDs }
    }

    func translate(_ ids: Set<UUID>, by delta: CGPoint, in doc: inout CanvasDocument) {
        // Moving a group moves everything in it.
        var ids = ids
        if !doc.groups.isEmpty {
            let groups = GroupIndex(doc)
            for id in ids where groups.byID[id] != nil { ids.formUnion(groups.contents(of: id)) }
        }
        var movedNodes = ids
        // Hidden descendants of collapsed tabs travel with them.
        let index = doc.index
        for id in ids where index.byID[id]?.isCollapsed == true { movedNodes.formUnion(index.descendants(of: id)) }
        for i in doc.nodes.indices where movedNodes.contains(doc.nodes[i].id) {
            doc.nodes[i].frame = doc.nodes[i].frame.translated(by: delta)
        }
        for i in doc.annotations.indices where ids.contains(doc.annotations[i].id) {
            doc.annotations[i].translate(by: delta)
        }
    }

    func nudgeSelection(by delta: CGPoint) {
        guard !selection.isEmpty else { return }
        let selected = selection
        perform("Move") { doc in
            translate(selected, by: delta, in: &doc)
            attachDrawings(selected, in: &doc)
        }
    }

    // MARK: Persistence

    /// The document as it should be saved (with the live camera and active tab).
    var documentForSaving: CanvasDocument {
        var doc = document
        doc.camera = preFocusCamera.flatMap { focusModeTabID == nil ? nil : $0 } ?? camera
        doc.activeNodeID = activeNodeID
        doc.focusModeTabID = focusModeTabID
        return doc.withoutPrivateTabs()
    }

    /// Coalesces saves: at most one pending write, `persistence.autosaveDelay` after the first change.
    /// Encoding and writing happen on a background queue.
    func scheduleSave() {
        guard !saveScheduled, !isClosed, !isPrivateCanvas else { return }
        saveScheduled = true
        let delay = config.persistence.autosaveDelay
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self else { return }
            self.saveScheduled = false
            self.saveInBackground()
        }
    }

    private func saveInBackground() {
        guard !isClosed, !isPrivateCanvas else { return }
        saveQueue.save(documentForSaving, to: currentStorage) { [weak self] result in
            switch result {
            case .success(nil): break
            case .success: Task { @MainActor in self?.refreshBackups() }
            case let .failure(error):
                let message = error.localizedDescription
                Task { @MainActor in self?.reportSaveError(message) }
            }
        }
    }

    /// Saves synchronously (on quit), including every open tab's history.
    func saveNow() {
        guard !isClosed, !isPrivateCanvas else { return }
        canvas?.saveTabStates(for: nil, synchronously: true)
        savePageText(synchronously: true)
        saveHistory(synchronously: true)
        do {
            try saveQueue.saveAndWait(documentForSaving, to: currentStorage)
        } catch {
            reportSaveError(error.localizedDescription)
        }
    }

    func writeTabState(_ data: Data, for id: UUID, synchronously: Bool = false) {
        guard !isClosed else { return }
        if isPrivate(id) { privateTabStates[id] = data; return }
        saveQueue.writeTabState(data, for: id, store: tabStates, synchronously: synchronously)
    }

    /// A tab's back/forward list: in memory for a private tab, else from disk.
    func tabState(for id: UUID) -> Data? {
        privateTabStates[id] ?? (isPrivate(id) ? nil : tabStates.read(id))
    }

    // MARK: Private browsing

    /// Whether a tab browses privately (and is never written to disk).
    func isPrivate(_ id: UUID) -> Bool { isPrivateCanvas || node(id)?.isPrivate == true }

    /// The canvas's name in its tab and in menus.
    var displayName: String {
        if document.title?.isEmpty == false || !document.nodes.isEmpty, !canvasName.isEmpty { return canvasName }
        return isPrivateCanvas ? "Private Canvas" : "New Canvas"
    }

    /// Renaming a canvas tab; an empty name goes back to naming it after its first tree.
    func renameCanvas(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let new: String? = trimmed.isEmpty ? nil : trimmed
        guard new != document.title else { return }
        perform("Rename Canvas") { $0.title = new }
    }

    func setCanvasBarShown(_ shown: Bool) {
        guard shown != showsCanvasBar else { return }
        showsCanvasBar = shown
        canvas?.needsLayout = true
    }

    /// Runs `work` once the canvas is on screen and laid out: placing a new tab or fitting the
    /// camera needs the window's size, which a canvas that was just switched to doesn't have yet.
    func whenOnScreen(_ work: @escaping @MainActor () -> Void) {
        if let canvas, canvas.window != nil, canvas.bounds.width > 0 {
            DispatchQueue.main.async { work() }
        } else {
            afterLayout.append(work)
        }
    }

    /// The canvas view was laid out in a window.
    func canvasDidLayout() {
        guard !afterLayout.isEmpty else { return }
        let work = afterLayout
        afterLayout = []
        DispatchQueue.main.async { work.forEach { $0() } }
    }

    var hasPrivateTabs: Bool { isPrivateCanvas || document.nodes.contains(where: \.isPrivate) }

    /// The cookies and storage private tabs share while any is open, never written to disk.
    var privateDataStore: WKWebsiteDataStore {
        if let browser { return browser.privateDataStore() }
        if let ownPrivateDataStore { return ownPrivateDataStore }
        let store = WKWebsiteDataStore.nonPersistent()
        ownPrivateDataStore = store
        return store
    }

    func writeFile(_ data: Data, to url: URL, synchronously: Bool) {
        guard !isClosed, !isPrivateCanvas else { return }
        saveQueue.write(data, to: url, synchronously: synchronously)
    }

    func removeFile(_ url: URL) { saveQueue.remove(url) }

    /// Storage with the current backup settings.
    private var currentStorage: DocumentStorage {
        var s = storage
        s.backupInterval = config.persistence.backupInterval
        s.keepRecent = config.persistence.keepRecentBackups
        s.keepDaily = config.persistence.keepDailyBackups
        return s
    }

    private func reportSaveError(_ message: String) {
        guard !notices.contains(where: { $0.source == .save }) else { return }
        notices.append(Notice(kind: .error, title: "Couldn't save the canvas", message: message, action: .revealData, source: .save))
    }

    func exportDocument() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Canvas.infinitycanvas.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DocumentStorage.encode(documentForSaving).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Opens a canvas export (replacing the canvas, after a backup) or an Excalidraw file (added to it).
    func importDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, Self.excalidrawType]
        panel.message = "Choose an exported canvas to open as a new canvas, or an Excalidraw drawing to add to this canvas."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importFile(url)
    }

    func importFile(_ url: URL, at target: CGPoint? = nil) {
        do {
            let data = try Data(contentsOf: url)
            if Excalidraw.looksLikeScene(String(decoding: data.prefix(400), as: UTF8.self)) {
                insert(try Excalidraw.parse(data), at: target ?? camera.worldCenter(viewSize: viewSize), actionName: "Import Excalidraw")
            } else if let browser {
                browser.newCanvas(with: try DocumentStorage.decode(data))
            } else {
                replaceDocument(with: try DocumentStorage.decode(data), actionName: "Import Canvas")
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static let excalidrawType = UTType(filenameExtension: "excalidraw", conformingTo: .json) ?? .json

    /// Adds an Excalidraw scene centered on `target` and selects it.
    func insert(_ scene: Excalidraw.Scene, at target: CGPoint, actionName: String) {
        guard !scene.isEmpty, let bounds = scene.bounds else {
            notices.append(Notice(kind: .warning, title: "Nothing to add", message: "The Excalidraw scene has no shapes, text or embeds this canvas can show."))
            return
        }
        var scene = scene
        scene.translate(by: target - bounds.center)
        for i in scene.annotations.indices where scene.annotations[i].kind == .text {
            scene.annotations[i].rect.size = TextMetrics.size(of: scene.annotations[i])
        }
        let added = scene
        perform(actionName) { doc in
            doc.nodes += added.nodes
            doc.annotations += added.annotations
            doc.groups += added.groups
        }
        selection = Set(added.nodes.map(\.id) + added.annotations.map(\.id))
        if scene.skipped > 0 {
            notices.append(Notice(kind: .warning, title: "Some Excalidraw elements were skipped",
                                  message: "\(scene.skipped) element\(scene.skipped == 1 ? "" : "s") (such as images) can't be shown here."))
        }
    }

    /// The selection (or everything) as an Excalidraw scene or clipboard.
    func excalidrawData(clipboard: Bool) throws -> Data {
        let all = selection.isEmpty
        let ids = all ? [] : expandedSelection
        let nodes = document.nodes.filter { all || ids.contains($0.id) }
        let annotations = document.annotations.filter { all || ids.contains($0.id) }
        return try Excalidraw.export(nodes: nodes, annotations: annotations, groups: document.groups,
                                     treeColors: structure.colors, clipboard: clipboard)
    }

    func copyAsExcalidraw() {
        guard let data = try? excalidrawData(clipboard: true) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
    }

    func exportExcalidraw() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = selection.isEmpty ? "Canvas.excalidraw" : "Selection.excalidraw"
        panel.allowedContentTypes = [Self.excalidrawType]
        panel.message = "Tabs become linked cards, groups become frames. Open it at excalidraw.com."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try excalidrawData(clipboard: false).write(to: url, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Replaces everything (import, restore). A backup of the current canvas is taken first.
    func replaceDocument(with newDocument: CanvasDocument, actionName: String) {
        _ = try? currentStorage.backup(documentForSaving)
        refreshBackups()
        perform(actionName) { $0 = newDocument }
        selection = []
        restoreActiveTab(newDocument.activeNodeID)
        canvas?.animateCamera(to: newDocument.camera)
    }

    func refreshBackups() {
        let list = storage.backups()
        if list != backups { backups = list }
    }

    func restoreBackup(_ backup: DocumentStorage.Backup) {
        do {
            replaceDocument(with: try storage.loadBackup(backup), actionName: "Restore Backup")
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func revealDataFolder() {
        if FileManager.default.fileExists(atPath: storage.fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([storage.fileURL])
        } else {
            NSWorkspace.shared.open(storage.directory)
        }
    }

    func clearCanvas() {
        _ = try? currentStorage.backup(documentForSaving)
        refreshBackups()
        perform("Clear Canvas") { doc in
            doc.nodes.removeAll()
            doc.annotations.removeAll()
        }
        selection = []
    }

    static func welcomeDocument() -> CanvasDocument {
        var doc = CanvasDocument()
        let start = BrowserNode(frame: CGRect(x: 0, y: 0, width: 1024, height: 720), url: "https://en.wikipedia.org/wiki/Tree_(graph_theory)",
                                createdAt: Date())
        doc.nodes = [start]
        var note = Annotation(kind: .text, rect: CGRect(x: 0, y: -150, width: 10, height: 10),
                              text: "Welcome! ⌘-click a link to open it as a child tab.\nDrag the ⊕ beside a tab to connect it or spawn a child.",
                              style: AnnotationStyle(fontFamily: .normal, fontSize: 24))
        note.rect.size = TextMetrics.size(of: note)
        note.tabID = start.id
        doc.annotations = [note]
        doc.camera = Camera(origin: CGPoint(x: -120, y: -220), zoom: 0.7)
        return doc
    }
}

// MARK: - Supporting types

/// Facts derived from the tree's shape. Cached until tabs are added, removed, re-parented or collapsed.
struct TreeStructure {
    let visibleIDs: Set<UUID>
    let childCounts: [UUID: Int]
    let rootByID: [UUID: UUID]
    /// Tree color (palette hex) for every tab.
    let colors: [UUID: String]

    init(document: CanvasDocument, palette: [String]) {
        let index = TreeIndex(document)
        visibleIDs = index.visibleIDs
        childCounts = index.childCounts
        rootByID = index.rootByID
        colors = TreeColoring.colors(for: index, palette: palette)
    }

    /// Whether the tree shape (not just positions) differs.
    static func differs(_ a: [BrowserNode], _ b: [BrowserNode]) -> Bool {
        guard a.count == b.count else { return true }
        for i in a.indices {
            let x = a[i], y = b[i]
            if x.id != y.id || x.parentID != y.parentID || x.isCollapsed != y.isCollapsed || x.color != y.color { return true }
        }
        return false
    }
}

/// A tree on the canvas, as the focus bar shows it.
struct TreeSummary: Identifiable, Equatable {
    /// Its first tab.
    let id: UUID
    let name: String
    /// Palette hex.
    let color: String?
    let tabCount: Int
    /// Tabs in it opened in the background and not looked at yet.
    var unreadCount = 0
}

struct Notice: Identifiable, Equatable {
    enum Kind { case info, warning, error }
    enum Action: Equatable { case reveal(URL), openConfig, revealData }
    enum Source { case general, config, save }

    let id = UUID()
    var kind: Kind
    var title: String
    var message: String
    var action: Action?
    var source: Source = .general
}

/// Rolling frame-time statistics for the performance HUD and the benchmark.
struct RenderStats: Equatable {
    var fps: Double = 0
    var drawMilliseconds: Double = 0
    var layoutMilliseconds: Double = 0
    var liveTabs = 0
    var snapshotTabs = 0
}

/// Serial background queue for saving: writes happen in order, and `saveAndWait` (on quit)
/// runs after anything already queued.
final class SaveQueue: Sendable {
    private let queue = DispatchQueue(label: "io.github.thomascamminady.InfinityBrowser.save", qos: .utility)

    /// Completes with the URL of the backup this save made, if it made one.
    func save(_ document: CanvasDocument, to storage: DocumentStorage, completion: @escaping @Sendable (Result<URL?, Error>) -> Void) {
        queue.async {
            completion(Result { try storage.save(document) })
        }
    }

    func saveAndWait(_ document: CanvasDocument, to storage: DocumentStorage) throws {
        try queue.sync { _ = try storage.save(document) }
    }

    func write(_ data: Data, to url: URL, synchronously: Bool) {
        let work = {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic])
        }
        if synchronously { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    func remove(_ url: URL) {
        queue.async { try? FileManager.default.removeItem(at: url) }
    }

    func writeTabState(_ data: Data, for id: UUID, store: TabStateStore, synchronously: Bool) {
        if synchronously {
            queue.sync { try? store.write(data, for: id) }
        } else {
            queue.async { try? store.write(data, for: id) }
        }
    }
}
