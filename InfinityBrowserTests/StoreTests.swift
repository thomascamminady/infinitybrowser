import CanvasCore
import Foundation
import Testing
import WebKit
@testable import InfinityBrowser

/// A store on a temporary folder with an empty canvas (no welcome tab).
@MainActor
func makeStore(config: String? = nil) -> CanvasStore {
    let store = CanvasStore(environment: .testing(config: config))
    store.document = CanvasDocument()
    store.viewSize = CGSize(width: 1400, height: 900)
    store.startConfig()
    return store
}

@MainActor
@Suite struct StoreTabTests {
    @Test func freshStoreShowsTheWelcomeCanvas() {
        let store = CanvasStore(environment: .testing())
        #expect(store.document.nodes.count == 1)
        #expect(store.notices.isEmpty)
    }

    @Test func openChildPlacesItBesideTheParentWithoutOverlap() throws {
        let store = makeStore()
        let root = store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let a = try #require(store.openChild(of: root, url: "https://b.example", focus: .background))
        let b = try #require(store.openChild(of: root, url: "https://c.example", focus: .background))
        let parent = try #require(store.node(root)?.frame)
        let first = try #require(store.node(a)?.frame)
        let second = try #require(store.node(b)?.frame)
        #expect(first.minX > parent.maxX)
        #expect(!first.intersects(second))
        #expect(store.node(a)?.parentID == root)
        // Background spawns leave the selection alone.
        #expect(store.selection == [root])
    }

    @Test func revealSelectsTheNewTab() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .reveal))
        #expect(store.selection == [child])
        #expect(store.activeNodeID == child)
    }

    @Test func spawnFollowsTheLayoutDirection() throws {
        let store = makeStore(config: #"{ "layout": { "direction": "down" } }"#)
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        #expect(try #require(store.node(child)?.frame).minY > 600)
    }

    @Test func autoLayoutTidiesTheTreeOnSpawn() throws {
        let store = makeStore(config: #"{ "spawn": { "autoLayout": "tree" } }"#)
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        var ids: [UUID] = []
        for _ in 0 ..< 4 { ids.append(try #require(store.openChild(of: root, url: "", focus: .background))) }
        let frames = ids.compactMap { store.node($0)?.frame }
        for i in frames.indices { for j in frames.indices where i < j { #expect(!frames[i].intersects(frames[j])) } }
        // A tidy tree is idempotent: tidying again changes nothing.
        let before = store.document
        store.tidyUp()
        #expect(store.document == before)
    }

    @Test func closeAndReopenRestoresTheTab() throws {
        let store = makeStore()
        let root = store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "https://b.example", focus: .background))
        let snapshot = try #require(store.node(child))
        store.closeNodes([child])
        #expect(store.node(child) == nil)
        #expect(store.document.closedTabs.count == 1)
        store.reopenClosedTab()
        #expect(store.node(child) == snapshot)
        #expect(store.selection == [child])
    }

    @Test func closingWithDescendantsRemembersTheWholeSubtree() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        let grandchild = try #require(store.openChild(of: child, url: "", focus: .background))
        store.closeNodes([child], includingDescendants: true)
        #expect(store.document.nodes.count == 1)
        store.reopenClosedTab()
        #expect(store.node(grandchild)?.parentID == child)
        #expect(store.node(child)?.parentID == root)
    }

    @Test func connectRefusesCycles() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        let other = store.addNode(url: "", frame: CGRect(x: 0, y: 2000, width: 800, height: 600))
        #expect(store.connect(other, to: child))
        #expect(store.node(other)?.parentID == child)
        #expect(!store.connect(root, to: other)) // would make a cycle
        #expect(store.node(root)?.parentID == nil)
        #expect(store.connect(other, to: nil))
        #expect(store.node(other)?.parentID == nil)
    }

    @Test func aRootsColorColorsItsTreeAndAChildCanHaveItsOwn() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        store.setColor([root], color: "#FF0000")
        #expect(store.structure.colors[child] == "#FF0000")
        store.setColor([child], color: "#00FF00")
        #expect(store.node(child)?.color == "#00FF00")
        #expect(store.structure.colors[child] == "#FF0000")
    }

    @Test func excalidrawScenesAreAddedCenteredAndSelected() throws {
        let store = makeStore()
        let scene = Excalidraw.Scene(
            nodes: [BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300), url: "https://example.com")],
            annotations: [Annotation(kind: .rectangle, rect: CGRect(x: 500, y: 0, width: 100, height: 100))])
        let before = store.document.nodes.count
        store.insert(scene, at: CGPoint(x: 5000, y: 5000), actionName: "Paste")
        #expect(store.document.nodes.count == before + 1)
        #expect(store.selection.count == 2)
        let added = try #require(store.document.annotations.last)
        #expect(added.rect.midX > 4000)
        // And the selection exports back to Excalidraw.
        let data = try store.excalidrawData(clipboard: true)
        #expect(try Excalidraw.parse(data).annotations.count == 1)
    }

    @Test func labelsAreSearchable() throws {
        let store = makeStore()
        let tab = store.addNode(url: "https://example.com", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.setLabel([tab], to: "  Read later ")
        #expect(store.node(tab)?.label == "Read later")
        #expect(store.searchTabs("later").map(\.node.id) == [tab])
        store.setLabel([tab], to: "")
        #expect(store.node(tab)?.label == nil)
    }

    @Test func groupsMoveTheirContentsAndChildrenJoinThem() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let other = store.addNode(url: "", frame: CGRect(x: 2000, y: 0, width: 800, height: 600))
        store.selection = [root]
        store.groupSelection()
        let group = try #require(store.selectedGroupIDs.first)
        #expect(store.groupLayout.rects[group] != nil)
        // A tab opened from a grouped tab joins the group.
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        #expect(store.groupIndex.parent[child] == group)
        #expect(store.groupIndex.parent[other] == nil)
        // Moving the group moves what is in it.
        let before = try #require(store.node(child)?.frame)
        store.selection = [group]
        store.nudgeSelection(by: CGPoint(x: 10, y: 0))
        #expect(store.node(child)?.frame.minX == before.minX + 10)
        #expect(store.node(other)?.frame.minX == 2000)
        // The group is searchable by its title and undo removes it.
        #expect(store.searchTabs("group").contains { $0.node.id == child })
        store.ungroupSelection()
        #expect(store.document.groups.isEmpty)
    }

    @Test func navigationFollowsTheScreenDirection() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let a = try #require(store.openChild(of: root, url: "", focus: .background))
        let b = try #require(store.openChild(of: root, url: "", focus: .background))
        store.selection = [root]
        store.navigate(.right)
        #expect(store.selection == [a] || store.selection == [b])
        store.selection = [a]
        store.navigate(.down)
        #expect(store.selection == [b])
        store.navigate(.left)
        #expect(store.selection == [root])
    }

    @Test func deleteSelectionRemovesTabsAndDrawings() {
        let store = makeStore()
        let tab = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let note = Annotation(kind: .rectangle, rect: CGRect(x: 0, y: 700, width: 100, height: 100))
        store.addAnnotation(note)
        store.selection = [tab, note.id]
        store.deleteSelection()
        #expect(store.document.nodes.isEmpty)
        #expect(store.document.annotations.isEmpty)
        #expect(store.document.closedTabs.count == 1)
    }

    @Test func structureCacheTracksTreeChangesNotMoves() throws {
        let store = makeStore()
        let root = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = try #require(store.openChild(of: root, url: "", focus: .background))
        #expect(store.structure.childCounts[root] == 1)
        store.toggleCollapsed(root)
        #expect(!store.structure.visibleIDs.contains(child))
        store.nudgeSelection(by: CGPoint(x: 10, y: 0))
        #expect(!store.structure.visibleIDs.contains(child))
    }
}

@MainActor
@Suite struct StoreConfigTests {
    @Test func configChangesReachTheStore() {
        let store = makeStore(config: #"{ "snapping": { "snapToGrid": true }, "grid": { "style": "none" } }"#)
        #expect(store.snapToGrid)
        #expect(!store.showGrid)
        store.settings.apply(text: #"{ "drawing": { "strokeWidth": 4 } }"#)
        #expect(store.style.strokeWidth == 4)
        #expect(store.showGrid)
    }

    @Test func brokenConfigKeepsTheLastGoodOneAndShowsANotice() {
        let store = makeStore(config: #"{ "grid": { "size": 40 } }"#)
        #expect(store.gridSize == 40)
        store.settings.apply(text: "{ not json")
        #expect(store.gridSize == 40)
        #expect(store.notices.contains { $0.source == .config && $0.kind == .error })
        store.settings.apply(text: "{}")
        #expect(!store.notices.contains { $0.source == .config })
    }

    @Test func zoomRangeIsClampedToTheConfig() {
        let store = makeStore(config: #"{ "camera": { "maxZoom": 2 } }"#)
        store.zoom(by: 100, animated: false)
        #expect(store.camera.zoom <= 2.0001)
    }

    @Test func missingConfigFileIsCreatedWithEverySetting() throws {
        let environment = AppEnvironment.testing()
        let settings = ConfigStore(fileURL: environment.configURL)
        settings.start(watch: false)
        let text = try String(contentsOf: environment.configURL, encoding: .utf8)
        #expect(text.contains("\"layout\""))
        #expect(text.contains("\"keyboard\""))
        #expect(ConfigLoader.load(text).issues.isEmpty)
    }
}

@MainActor
@Suite struct KeyBindingTests {
    @Test func toolKeysComeFromTheConfig() {
        let bindings = KeyBindings(AppConfig.default.keyboard)
        #expect(bindings.tool(for: KeyEvent(characters: "r", namedKey: nil, modifiers: [])) == .rectangle)
        #expect(bindings.tool(for: KeyEvent(characters: "2", namedKey: nil, modifiers: [])) == .rectangle)
        #expect(bindings.tool(for: KeyEvent(characters: "r", namedKey: nil, modifiers: [.command])) == nil)
    }

    @Test func canvasActionsMatchNamedKeysAndShiftedSymbols() {
        let bindings = KeyBindings(AppConfig.default.keyboard)
        #expect(bindings.canvasAction(for: KeyEvent(characters: "", namedKey: "left", modifiers: [.option])) == "navigateLeft")
        #expect(bindings.canvasAction(for: KeyEvent(characters: "?", namedKey: nil, modifiers: [.shift])) == "showShortcuts")
        #expect(bindings.canvasAction(for: KeyEvent(characters: "!", namedKey: nil, modifiers: [.shift])) == "zoomToFit")
        #expect(bindings.canvasAction(for: KeyEvent(characters: "", namedKey: "delete", modifiers: [])) == "deleteSelection")
    }

    @Test func rebindingAndUnbinding() {
        var keyboard = AppConfig.default.keyboard
        keyboard.tools["pen"] = "b"
        keyboard.menu["newTab"] = ""
        keyboard.menu["tidyUp"] = "ctrl+shift+t"
        let bindings = KeyBindings(keyboard)
        #expect(bindings.tool(for: KeyEvent(characters: "b", namedKey: nil, modifiers: [])) == .pen)
        #expect(bindings.tool(for: KeyEvent(characters: "p", namedKey: nil, modifiers: [])) == nil)
        #expect(bindings.shortcut("newTab") == nil)
        #expect(bindings.shortcut("tidyUp") == .init("t", modifiers: [.control, .shift]))
    }

    @Test func everyDefaultMenuShortcutIsUsable() {
        let bindings = KeyBindings(AppConfig.default.keyboard)
        for (name, keys) in AppConfig.default.keyboard.menu where !keys.isEmpty {
            #expect(bindings.shortcut(name) != nil, "\(name): \(keys)")
        }
    }
}

@MainActor
@Suite struct StorePersistenceTests {
    @Test func savedCanvasComesBackAfterRelaunch() throws {
        let environment = AppEnvironment.testing()
        let store = CanvasStore(environment: environment)
        store.document = CanvasDocument()
        let root = store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        _ = store.openChild(of: root, url: "https://b.example", focus: .reveal)
        store.closeNodes(Set(store.selectedNodeIDs))
        store.camera = Camera(origin: CGPoint(x: 120, y: -40), zoom: 0.5)
        store.saveNow()

        let relaunched = CanvasStore(environment: environment)
        #expect(relaunched.document.nodes == store.document.nodes)
        #expect(relaunched.document.closedTabs.count == 1)
        #expect(relaunched.camera == store.camera)
        #expect(relaunched.activeNodeID == store.activeNodeID)
        #expect(relaunched.notices.isEmpty)
    }

    @Test func damagedCanvasIsRecoveredFromABackupWithANotice() throws {
        let environment = AppEnvironment.testing()
        let store = CanvasStore(environment: environment)
        store.document = CanvasDocument()
        store.addNode(url: "https://keep.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.saveNow()
        _ = try store.storage.backup(store.documentForSaving)
        try Data("{ broken".utf8).write(to: store.storage.fileURL)

        let relaunched = CanvasStore(environment: environment)
        #expect(relaunched.document.nodes.first?.url == "https://keep.example")
        #expect(relaunched.notices.contains { $0.kind == .warning })
    }

    @Test func clearingTheCanvasTakesABackupFirst() {
        let store = makeStore()
        store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let before = store.backups.count
        store.clearCanvas()
        #expect(store.document.nodes.isEmpty)
        #expect(store.backups.count == before + 1)
        let restored = try? store.storage.loadBackup(store.backups[0])
        #expect(restored?.nodes.first?.url == "https://a.example")
    }
}

@MainActor
@Suite struct FocusModeTests {
    /// A root with one child; focus mode switches instantly in these tests.
    private func tree(_ focusConfig: String = "") -> (CanvasStore, root: UUID, child: UUID) {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 \#(focusConfig) }, "spawn": { "animate": false } }"#)
        let root = store.addNode(url: "https://example.com", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let child = store.addNode(url: "https://example.org", parent: root)
        return (store, root, child)
    }

    @Test func doubleClickingATabFillsTheWindowAndBack() {
        let (store, root, child) = tree()
        store.doubleClickTab(child)
        #expect(store.focusModeTabID == child)
        store.doubleClickTab(child)
        #expect(store.focusModeTabID == nil)
        #expect(store.selection == [child])
        _ = root
    }

    @Test func doubleClickingCanJustZoomToTheTab() {
        let (store, _, child) = tree(#", "doubleClickHeader": false"#)
        store.doubleClickTab(child)
        #expect(store.focusModeTabID == nil)
        #expect(store.selection == [child])
    }

    @Test func entersAndLeavesWithoutLosingTheCanvasView() {
        let (store, root, _) = tree()
        let camera = store.camera
        store.enterFocusMode(root)
        #expect(store.focusModeTabID == root)
        #expect(store.selection == [root])
        #expect(store.documentForSaving.focusModeTabID == root)
        #expect(store.documentForSaving.camera == camera)
        store.exitFocusMode()
        #expect(store.focusModeTabID == nil)
        #expect(store.documentForSaving.focusModeTabID == nil)
    }

    @Test func tabNavigationSwitchesTheFocusedTab() {
        let (store, root, child) = tree()
        store.enterFocusMode(root)
        store.focusNode(child)
        #expect(store.focusModeTabID == child)
        #expect(store.focusPath?.ancestors.map(\.id) == [root])
        store.switchFocusMode(to: root)
        #expect(store.focusPath?.children.map(\.id) == [child])
    }

    @Test func closingTheFocusedTabGoesBackToItsParent() {
        let (store, root, child) = tree()
        store.enterFocusMode(child)
        store.closeNodes([child])
        #expect(store.focusModeTabID == root)
        store.closeNodes([root])
        #expect(store.focusModeTabID == nil)
    }

    @Test func newTabsFollowTheConfiguredPolicy() async throws {
        // stay: keep reading; the new tab is highlighted in the tree bar.
        var (store, root, _) = tree(#", "newTabs": "stay""#)
        store.enterFocusMode(root)
        let stayed = try #require(store.openChild(of: root, url: "https://a.example", focus: .reveal))
        #expect(store.focusModeTabID == root)
        #expect(store.focusBarHighlight == stayed)

        // follow: straight to the new tab.
        (store, root, _) = tree(#", "newTabs": "follow""#)
        store.enterFocusMode(root)
        let followed = try #require(store.openChild(of: root, url: "https://b.example", focus: .reveal))
        #expect(store.focusModeTabID == followed)

        // canvas: back to the canvas, with the new tab selected.
        (store, root, _) = tree(#", "newTabs": "canvas""#)
        store.enterFocusMode(root)
        let shown = try #require(store.openChild(of: root, url: "https://c.example", focus: .reveal))
        #expect(store.focusModeTabID == nil)
        #expect(store.selection == [shown])

        // peek (the default): the canvas first, then the new tab.
        (store, root, _) = tree()
        store.enterFocusMode(root)
        let peeked = try #require(store.openChild(of: root, url: "https://d.example", focus: .reveal))
        #expect(store.focusModeTabID == nil)
        try await Task.sleep(for: .milliseconds(150))
        #expect(store.focusModeTabID == peeked)

        // Background tabs (⌘-click) stay by default.
        store.openChild(of: peeked, url: "https://e.example", focus: .background)
        #expect(store.focusModeTabID == peeked)
    }

    @Test func zoomCommandsZoomThePageInFocusMode() {
        let (store, root, _) = tree()
        store.enterFocusMode(root)
        let camera = store.camera
        store.zoomIn()
        #expect(store.camera == camera)
        #expect((store.node(root)?.pageZoom ?? 1) > 1)
        store.resetZoom()
        #expect(store.node(root)?.pageZoom == 1)
    }
}

@MainActor
@Suite struct FocusModeTargetTests {
    @Test func withNothingSelectedTheMostVisibleTabIsFocused() {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0 } }"#)
        let big = store.addNode(url: "https://example.com", frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        _ = store.addNode(url: "https://example.org", frame: CGRect(x: 5000, y: 5000, width: 400, height: 300))
        store.camera = Camera(origin: .zero, zoom: 1)
        store.selection = []
        store.activeNodeID = nil
        store.enterFocusMode()
        #expect(store.focusModeTabID == big)
    }
}

@MainActor
@Suite struct FindAndPageTextTests {
    @Test func tabsAreFoundByWhatTheirPageSays() throws {
        let store = makeStore()
        let wiki = store.addNode(url: "https://en.wikipedia.org/wiki/Lemniscate", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let news = store.addNode(url: "https://news.example", frame: CGRect(x: 1000, y: 0, width: 800, height: 600))
        store.updateNodeMetadata(wiki, url: nil, title: "Lemniscate - Wikipedia")
        store.recordPageText(news, url: "https://news.example", text: "Today:\n  a new lemniscate-shaped bridge opens.")
        let results = store.searchTabs("lemniscate")
        #expect(results.map(\.node.id) == [wiki, news], "title matches first, then page text")
        let snippet = try #require(results[1].match.snippet)
        #expect(snippet.text.contains("lemniscate-shaped bridge"))

        // Opening a page-text result shows the tab with find in page already searching for the word.
        store.openSearchResult(results[1].match)
        #expect(store.findBar?.tabID == news)
        #expect(store.findBar?.query == "lemniscate")
        store.closeFindBar()
        #expect(store.findBar == nil)
    }

    @Test func pageTextIsKeptAcrossLaunchesAndCanBeTurnedOff() async throws {
        let environment = AppEnvironment.testing()
        let store = CanvasStore(environment: environment)
        store.document = CanvasDocument()
        store.startConfig()
        let tab = store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.recordPageText(tab, url: "https://a.example", text: "The quick brown fox")
        store.saveNow()

        let relaunched = CanvasStore(environment: environment)
        relaunched.startConfig()
        for _ in 0 ..< 50 where relaunched.pageText.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(relaunched.searchTabs("brown fox").map(\.node.id) == [tab])

        // Turning it off forgets what was kept, and nothing new is recorded.
        relaunched.settings.apply(text: #"{ "browser": { "indexPageText": false } }"#)
        #expect(relaunched.pageText.isEmpty)
        relaunched.recordPageText(tab, url: "https://a.example", text: "Something else")
        #expect(relaunched.pageText.isEmpty)
        #expect(relaunched.searchTabs("brown").isEmpty)
    }

    @Test func findRemembersTheLastQueryAndNeedsATab() throws {
        let store = makeStore()
        store.showFindBar()
        #expect(store.findBar == nil, "nothing to search in")
        let tab = store.addNode(url: "https://a.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        store.selection = [tab]
        store.showFindBar()
        #expect(store.findBar?.tabID == tab)
        store.findBar?.query = "needle"
        store.find()
        store.closeFindBar()
        store.findNext(backwards: false)
        #expect(store.findBar?.query == "needle", "Find Next with the bar closed searches for the last query again")
        // ⌘F while open keeps the bar and asks for the cursor back.
        let request = try #require(store.findBar?.focusRequest)
        store.showFindBar()
        #expect(store.findBar?.focusRequest == request + 1)
        // Closing the tab closes find.
        store.closeNodes([tab])
        store.find()
        #expect(store.findBar == nil)
    }
}

@MainActor
@Suite struct HistoryAndSuggestionTests {
    @Test func visitedPagesCompleteAndOpenTabsAreOffered() throws {
        let store = makeStore()
        let editing = store.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let wiki = store.addNode(url: "https://en.wikipedia.org/wiki/Lemniscate", frame: CGRect(x: 1000, y: 0, width: 800, height: 600))
        store.updateNodeMetadata(wiki, url: nil, title: "Lemniscate - Wikipedia")
        store.recordVisit(url: "https://news.ycombinator.com/", title: "Hacker News")

        let news = store.addressSuggestions(for: "new", editing: editing)
        #expect(news.completion == "news.ycombinator.com")
        #expect(news.suggestions.first?.kind == .history)
        let tab = store.addressSuggestions(for: "lemni", editing: editing)
        #expect(tab.suggestions.first?.kind == .openTab(wiki), "an open tab is offered to switch to")
        #expect(store.addressSuggestions(for: "lemni", editing: wiki).suggestions.isEmpty, "not the tab being edited")

        store.switchToTab(wiki, from: editing)
        #expect(store.node(editing) == nil, "a blank tab switched away from closes")
        let other = store.addNode(url: "", frame: CGRect(x: 0, y: 1000, width: 800, height: 600))
        store.switchToTab(other, from: wiki)
        #expect(store.node(wiki) != nil, "a tab with a page stays")
    }

    @Test func historyIsKeptAcrossLaunchesAndCanBeClearedOrTurnedOff() async throws {
        let environment = AppEnvironment.testing()
        let store = CanvasStore(environment: environment)
        store.document = CanvasDocument()
        store.startConfig()
        store.recordVisit(url: "https://a.example/page", title: "Page A")
        store.saveNow()

        let relaunched = CanvasStore(environment: environment)
        relaunched.startConfig()
        for _ in 0 ..< 50 where relaunched.history.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(relaunched.addressSuggestions(for: "a.ex", editing: nil).completion == "a.example")

        relaunched.recordPageText(UUID(), url: "https://a.example", text: "ignored: no such tab")
        relaunched.clearHistory()
        #expect(relaunched.history.isEmpty && relaunched.pageText.isEmpty)
        #expect(relaunched.addressSuggestions(for: "a.ex", editing: nil).completion == nil)

        relaunched.settings.apply(text: #"{ "browser": { "keepHistory": false, "inlineCompletion": false } }"#)
        relaunched.recordVisit(url: "https://b.example", title: "B")
        #expect(relaunched.history.isEmpty, "nothing is recorded while history is off")
    }

    @Test func theIndexIsPreparedInTheBackground() async throws {
        let store = makeStore()
        store.recordVisit(url: "https://a.example", title: "A")
        store.prepareAddressSuggestions(editing: nil)
        for _ in 0 ..< 50 where store.addressIndexCache == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.addressIndexCache?.key == store.addressIndexKey(editing: nil))
        // A new visit makes it stale, so the next keystroke sees it.
        store.recordVisit(url: "https://b.example", title: "B")
        #expect(store.addressSuggestions(for: "b.e", editing: nil).completion == "b.example")
    }
}

@MainActor
@Suite struct GroupPillTests {
    /// Zoomed out, a group's padding shrinks on screen; its rectangle grows upward so the title pill
    /// never covers the titles of the tabs inside.
    @Test func thePillGetsRoomAboveTheTabsWhenZoomedOut() {
        let store = makeStore(config: #"{ "groups": { "padding": 56 } }"#)
        let canvas = CanvasView(store: store)
        let world = CGRect(x: 100, y: 200, width: 1000, height: 600)

        let near = Camera(origin: .zero, zoom: 1)
        #expect(canvas.groupScreenRect(world, camera: near) == near.toScreen(world))

        let far = Camera(origin: .zero, zoom: 0.2)
        let plain = far.toScreen(world)
        let grown = canvas.groupScreenRect(world, camera: far)
        #expect(grown.maxY == plain.maxY)
        #expect(grown.minX == plain.minX && grown.width == plain.width)
        let room = (plain.minY - grown.minY) + 56 * 0.2
        #expect(abs(room - (OverlayView.labelHeight + 10)) < 0.001)
    }
}

@MainActor
@Suite struct TreeJumpTests {
    /// root → a, b (b below a); a → a1.
    private func family() -> (CanvasStore, root: UUID, a: UUID, b: UUID, a1: UUID) {
        let store = makeStore(config: #"{ "focusMode": { "animationDuration": 0, "peekSeconds": 0 }, "spawn": { "animate": false, "autoLayout": "off" } }"#)
        let size = CGSize(width: 800, height: 600)
        let root = store.addNode(url: "https://root.example", frame: CGRect(origin: .zero, size: size))
        let a = store.addNode(url: "https://a.example", frame: CGRect(origin: CGPoint(x: 1200, y: 0), size: size))
        let b = store.addNode(url: "https://b.example", frame: CGRect(origin: CGPoint(x: 1200, y: 900), size: size))
        let a1 = store.addNode(url: "https://a1.example", frame: CGRect(origin: CGPoint(x: 2400, y: 0), size: size))
        store.connect(a, to: root)
        store.connect(b, to: root)
        store.connect(a1, to: a)
        return (store, root, a, b, a1)
    }

    @Test func stepsGoUpDownAndAcross() {
        let (store, root, a, b, a1) = family()
        store.selection = [a]
        store.go(.parent)
        #expect(store.selection == [root])
        store.go(.child)
        #expect(store.selection == [a], "the child most in line")
        store.go(.nextSibling)
        #expect(store.selection == [b])
        store.go(.previousSibling)
        #expect(store.selection == [a])
        store.go(.child)
        #expect(store.selection == [a1])
    }

    @Test func inFocusModeTheyChangeTheTabThatFillsTheWindow() {
        let (store, root, a, _, _) = family()
        store.enterFocusMode(a, animated: false)
        store.go(.parent)
        #expect(store.focusModeTabID == root)
    }

    @Test func relativesListParentChildrenThenSiblings() {
        let (store, root, a, b, a1) = family()
        let relatives = store.relatives(of: a)
        #expect(relatives.map(\.id) == [root, a1, b])
        #expect(relatives.map(\.relation) == [.parent, .child, .sibling])
        #expect(store.relatives(of: root).map(\.id) == [a, b])
    }

    @Test func fAndMWorkOnTheCanvas() {
        let (store, _, a, _, _) = family()
        let canvas = CanvasView(store: store)
        store.selection = [a]
        #expect(canvas.performCanvasAction("toggleFocusMode"))
        #expect(store.focusModeTabID == a)
        let shown = store.showMinimap
        #expect(canvas.performCanvasAction("toggleMinimap"))
        #expect(store.showMinimap == !shown)
    }

    @Test func movingATabTakesItsSubtreeAndDropsTheLinkUp() {
        let (store, root, a, _, a1) = family()
        let moving = store.tabsToMove([a])
        #expect(moving == [a, a1])
        let moved = store.documentForMoving(moving, active: a)
        #expect(Set(moved.nodes.map(\.id)) == [a, a1])
        #expect(moved.node(a)?.parentID == nil, "its parent stays behind")
        #expect(moved.node(a1)?.parentID == a)
        store.closeNodes(moving, remember: false)
        #expect(store.document.nodes.map(\.id) == [root, store.document.nodes.last!.id])
        #expect(!store.canReopenClosedTab, "moved tabs aren't offered by Reopen Last Closed Tab")
    }
}

@MainActor
@Suite struct WindowTests {
    @Test func closingKeepsACanvasUnlessItIsBlank() throws {
        let environment = AppEnvironment.testing()
        let browser = Browser(environment: environment)
        #expect(browser.launchCanvasID == CanvasLibrary.mainID)

        let main = browser.store(for: CanvasLibrary.mainID)
        browser.windowAppeared(CanvasLibrary.mainID)
        #expect(browser.activeStore === main)
        #expect(main.browser === browser)

        // A canvas with a page is kept for Recently Closed Windows.
        let kept = browser.store(for: "kept")
        browser.windowAppeared("kept")
        kept.addNode(url: "https://kept.example", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        browser.windowWillClose("kept")
        #expect(browser.library.recentlyClosed.map(\.id) == ["kept"])
        #expect(browser.library.recentlyClosed.first?.tabCount == 1)
        let keptFolder = CanvasLibrary.directory(for: "kept", in: environment.dataDirectory)
        #expect(FileManager.default.fileExists(atPath: keptFolder.appendingPathComponent("canvas.json").path))

        // A canvas with nothing in it is deleted.
        let blank = browser.store(for: "blank")
        browser.windowAppeared("blank")
        blank.addNode(url: "", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        browser.windowWillClose("blank")
        #expect(browser.library.entry("blank") == nil)

        // History is one for every window.
        main.recordVisit(url: "https://shared.example/page", title: "Shared")
        let other = browser.store(for: "other")
        #expect(other.addressSuggestions(for: "shared.ex", editing: nil).completion == "shared.example")
    }

    @Test func aWindowCanStartFromTabs() throws {
        let environment = AppEnvironment.testing()
        let browser = Browser(environment: environment)
        var doc = CanvasDocument()
        doc.nodes = [BrowserNode(frame: CGRect(x: 0, y: 0, width: 800, height: 600), url: "https://moved.example", title: "Moved")]
        browser.newWindow(with: doc)
        // No SwiftUI here to open the window: the canvas is on disk, ready for it.
        let folders = try FileManager.default.contentsOfDirectory(atPath: environment.dataDirectory.appendingPathComponent("Canvases").path)
        #expect(folders.count == 1)
        let store = browser.store(for: folders[0])
        #expect(store.document.nodes.map(\.url) == ["https://moved.example"])
        #expect(store.canvasName == "Moved")
    }
}

@Suite struct LinkClickTests {
    @Test func onlyCommandOrMiddleClicksInThePageOpenChildTabs() {
        let link = WKNavigationType.linkActivated
        #expect(NodeView.opensChildTab(type: link, flags: .command, buttons: 1, fromThisPage: true))
        #expect(NodeView.opensChildTab(type: link, flags: [], buttons: 4, fromThisPage: true), "middle click")
        #expect(!NodeView.opensChildTab(type: link, flags: [], buttons: 1, fromThisPage: true), "a plain click navigates")
        #expect(!NodeView.opensChildTab(type: link, flags: [], buttons: 2, fromThisPage: true),
                "a link chosen from the right-click menu carries the right button")
        #expect(!NodeView.opensChildTab(type: link, flags: .command, buttons: 2, fromThisPage: false),
                "a new tab loading its link must not open another one")
        #expect(!NodeView.opensChildTab(type: .formSubmitted, flags: .command, buttons: 1, fromThisPage: true))
    }
}

@MainActor @Suite struct WindowTopTests {
    @Test func theToolbarMinimizesAndComesBack() {
        let store = makeStore()
        #expect(!store.toolbarCollapsed)
        #expect(store.toolbarBottom == 54)
        store.setToolbarCollapsed(true)
        #expect(store.toolbarCollapsed)
        #expect(store.toolbarBottom == 42, "the small button is shorter")
        store.setToolbarCollapsed(false)
        #expect(store.toolbarBottom == 54)
        #expect(makeStore().toolbarCollapsed == false, "tests don't remember the choice")
    }

    @Test func withoutAToolbarTheStripIsTheTitleBar() {
        let store = makeStore(config: #"{ "appearance": { "showToolbar": false } }"#)
        #expect(store.toolbarBottom == 0)
        #expect(TitleBarDoubleClick.stripContains(CGPoint(x: 400, y: 20), titleBarHeight: 28, toolbarBottom: store.toolbarBottom))
        #expect(!TitleBarDoubleClick.stripContains(CGPoint(x: 400, y: 40), titleBarHeight: 28, toolbarBottom: store.toolbarBottom))
    }

    @Test func theStripReachesTheBottomOfTheToolbar() {
        #expect(TitleBarDoubleClick.stripContains(CGPoint(x: 10, y: 50), titleBarHeight: 28, toolbarBottom: 54))
        #expect(!TitleBarDoubleClick.stripContains(CGPoint(x: 10, y: 60), titleBarHeight: 28, toolbarBottom: 54))
        #expect(!TitleBarDoubleClick.stripContains(CGPoint(x: 10, y: -1), titleBarHeight: 28, toolbarBottom: 54))
    }

    @Test func followsTheSystemTitleBarSetting() {
        #expect(TitleBarDoubleClick(setting: "Fill") == .zoom)
        #expect(TitleBarDoubleClick(setting: "Maximize") == .zoom)
        #expect(TitleBarDoubleClick(setting: nil) == .zoom, "unset is the system default, Fill")
        #expect(TitleBarDoubleClick(setting: "Minimize") == .minimize)
        #expect(TitleBarDoubleClick(setting: "None") == .nothing)
    }
}
