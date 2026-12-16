import CoreGraphics
import Foundation

/// Everything that can be configured. Loaded from `~/.config/infinitybrowser/config.json`
/// (JSON with comments); any key left out falls back to the default below.
public struct AppConfig: Codable, Equatable, Sendable {
    public var appearance = Appearance()
    public var grid = Grid()
    public var tabs = Tabs()
    public var edges = Edges()
    public var groups = Groups()
    public var focusMode = FocusMode()
    public var layout = Layout()
    public var spawn = Spawn()
    public var camera = CameraSettings()
    public var snapping = Snapping()
    public var minimap = Minimap()
    public var drawing = Drawing()
    public var browser = Browser()
    public var passwords = Passwords()
    public var keyboard = Keyboard()
    public var persistence = Persistence()
    public var performance = Performance()

    public init() {}

    public static let `default` = AppConfig()

    // MARK: Sections

    public struct Appearance: Codable, Equatable, Sendable {
        public var theme: ThemeMode = .system
        /// "system" follows the macOS accent color, or "#RRGGBB".
        public var accentColor = "system"
        public var canvasBackground = ThemedColor(light: "#F9F9FA", dark: "#131417")
        public var showToolbar = true
        public var showZoomControls = true
        public var showTreeBar = true
        public var floatingPanelCornerRadius: CGFloat = 12
    }

    public struct Grid: Codable, Equatable, Sendable {
        public var style: GridStyle = .dots
        public var size: CGFloat = 24
        /// When dots would be closer than this on screen, the grid gets 4× coarser.
        public var minScreenSpacing: CGFloat = 14
        public var dotSize: CGFloat = 1.6
        public var color = ThemedColor(light: "#00000022", dark: "#FFFFFF1A")
    }

    public struct Tabs: Codable, Equatable, Sendable {
        public var defaultWidth: CGFloat = 1024
        public var defaultHeight: CGFloat = 720
        public var minWidth: CGFloat = 320
        public var minHeight: CGFloat = 220
        public var cornerRadius: CGFloat = 12
        public var headerHeight: CGFloat = 40
        public var shadow = true
        public var shadowOpacity: CGFloat = 0.16
        public var showTitles = true
        public var titleFontSize: CGFloat = 12.5
        /// Tabs further than this (screen points) outside the window are not loaded until needed.
        public var lazyLoadMargin: CGFloat = 200
        public var lazyLoad = true
        /// Tabs never opened yet don't start loading while zoomed out further than this.
        public var lazyLoadMinZoom: CGFloat = 0.2
        /// At most this many tabs start loading per frame (nearest to the center first), so
        /// revealing many tabs at once doesn't stall the canvas.
        public var loadsPerFrame = 2
        /// Loaded tabs beyond this many are unloaded (hibernated), least recently seen first,
        /// once they have been off screen for `hibernateAfterSeconds`. 0 = never.
        public var maxLiveTabs = 40
        public var hibernateAfterSeconds: Double = 120
        /// Page zoom applied to new tabs (1 = 100%).
        public var defaultPageZoom: CGFloat = 1
        /// Below this canvas zoom, pages are shown as still snapshots (much faster with many tabs). 0 = always live.
        public var snapshotBelowZoom: CGFloat = 0.3
    }

    public struct Edges: Codable, Equatable, Sendable {
        public var style: EdgeStyle = .curved
        public var width: CGFloat = 2.5
        public var minScreenWidth: CGFloat = 1.2
        public var color = ThemedColor(light: "#0000004D", dark: "#FFFFFF57")
        /// Give every tree its own hue.
        public var colorByTree = true
        public var treePalette: [String] = ["#5B5BD6", "#12A594", "#E5484D", "#F76B15", "#8E4EC6", "#0090FF", "#E93D82", "#46A758"]
        public var treeColorOpacity: CGFloat = 0.55
        public var arrowheads = false
        public var endpointDots = true
        /// Emphasize the path from the selected tab to its root and its children.
        public var highlightSelection = true
        public var cornerRadius: CGFloat = 24
        /// Edges sharing a side of a tab fan out along it instead of starting at one point.
        public var spreadEnds = true
        /// Connect along `layout.direction` whenever a child lies that way.
        public var followLayoutDirection = true
    }

    public struct Layout: Codable, Equatable, Sendable {
        public var mode: LayoutMode = .tree
        public var direction: LayoutDirection = .right
        /// Space between siblings.
        public var siblingGap: CGFloat = 120
        /// Space between a parent and its children.
        public var levelGap: CGFloat = 160
        /// Space between separate trees.
        public var treeGap: CGFloat = 220
        public var parentAlignment: ParentAlignment = .center
        public var animate = true
        public var animationDuration: Double = 0.45
        /// Keep the camera on the result after tidying up.
        public var followCamera = true
    }

    public struct Spawn: Codable, Equatable, Sendable {
        public var placement: SpawnPlacement = .nextToSiblings
        /// Re-run the layout of the tree after a child tab is added.
        public var autoLayout: AutoLayout = .off
        /// What happens to the camera when a ⌘-clicked link opens (or one chosen from the page's menu).
        public var commandClick: SpawnFocus = .background
        /// What happens for target=_blank links and window.open().
        public var newWindowLinks: SpawnFocus = .reveal
        /// ⌘-clicking a link the page already opened goes back to that tab instead of opening a copy.
        public var reuseOpenLinks = true
        public var childSize: ChildSize = .parent
        /// New tabs grow out of their parent.
        public var animate = true
        public var animationDuration: Double = 0.32
    }

    public struct CameraSettings: Codable, Equatable, Sendable {
        public var minZoom: CGFloat = 0.04
        public var maxZoom: CGFloat = 4
        public var zoomStep: CGFloat = 1.25
        public var pinchSensitivity: CGFloat = 1
        public var scrollZoomSensitivity: CGFloat = 1
        /// Below this zoom, scrolling over a page pans the canvas instead of the page.
        public var panCanvasBelowZoom: CGFloat = 0.42
        /// Which pages scrolling reaches on the canvas; everywhere else it pans.
        public var pageScrolling: PageScrolling = .selected
        public var flyDuration: Double = 0.38
        public var focusPadding: CGFloat = 36
        public var focusMaxZoom: CGFloat = 1
        public var fitPadding: CGFloat = 80
        /// Pan the canvas when dragging items near the window edge.
        public var autoscroll = true
    }

    public struct Snapping: Codable, Equatable, Sendable {
        public var smartGuides = true
        /// Screen points.
        public var threshold: CGFloat = 7
        public var snapToGrid = false
        public var guideColor = "#E93D82"
    }

    public struct Groups: Codable, Equatable, Sendable {
        /// Space between a group's border and its contents, in canvas points.
        public var padding: CGFloat = 56
        public var cornerRadius: CGFloat = 28
        public var fillOpacity: CGFloat = 0.07
        public var borderOpacity: CGFloat = 0.45
        public var borderWidth: CGFloat = 1.5
        public var titleFontSize: CGFloat = 13
        /// Title of a new group (rename it from its context menu or by double-clicking the title).
        public var defaultTitle = "Group"
        /// Tabs opened from a tab in a group join that group.
        public var childrenJoinParentGroup = true
        /// Color of a new group: "auto" picks the next color from `edges.treePalette`, "none", or a color.
        public var defaultColor = "auto"
    }

    /// One tab fills the window at 100%, like a tab in any other browser; the canvas comes back
    /// when you ask for it or when a page opens a new tab.
    public struct FocusMode: Codable, Equatable, Sendable {
        /// When a page opens a tab in front (target=_blank links, New Tab, New Child Tab).
        public var newTabs: FocusNewTab = .peek
        /// When a tab opens in the background (⌘-click).
        public var backgroundTabs: FocusNewTab = .stay
        /// How long a peek shows the canvas before focusing the new tab.
        public var peekSeconds: Double = 0.8
        public var animationDuration: Double = 0.3
        /// Double-clicking a tab's header toggles focus mode (otherwise it zooms the canvas to the tab).
        public var doubleClickHeader = true
        /// Pinch in on a focused page to go back to the canvas; keep pinching out on a tab that
        /// already fills the window to focus it.
        public var pinch = true
        /// The bar above the page showing the tab's parents and children.
        public var showTreeBar = true
        /// Come back in focus mode if the app was quit in it.
        public var restoreOnLaunch = true
    }

    public struct Minimap: Codable, Equatable, Sendable {
        public var visibility: MinimapVisibility = .always
        public var position: Corner = .bottomRight
        public var width: CGFloat = 220
        public var height: CGFloat = 150
        public var showEdges = true
        public var showDrawings = true
        public var colorByTree = true
        public var showLabels = true
        public var opacity: CGFloat = 1
    }

    public struct Drawing: Codable, Equatable, Sendable {
        public var strokeColor = "ink"
        /// "none" or a color.
        public var fillColor = "none"
        public var fillStyle: FillStyle = .hachure
        public var strokeWidth: CGFloat = 2
        public var strokeStyle: StrokeDash = .solid
        public var sloppiness = 1
        public var fontFamily: FontFamily = .normal
        public var fontSize: CGFloat = 28
        public var opacity: CGFloat = 1
        /// Drawings made while zoomed out are scaled so they look the same on screen.
        public var scaleWithZoom = true
        public var keepToolActive = false
        /// A drawing on or beside a tab belongs to it: it moves, hides and closes with the tab.
        public var attachToTabs = true
        /// How near a tab (in canvas points) a drawing must be to belong to it.
        public var attachDistance: CGFloat = CanvasDocument.attachDistance
        public var ink = ThemedColor(light: "#1E1E1E", dark: "#E1E1E6")
        public var strokePalette: [String] = ["ink", "#E03131", "#2F9E44", "#1971C2", "#F08C00", "#9C36B5"]
        public var fillPalette: [String] = ["none", "#FFC9C9", "#B2F2BB", "#A5D8FF", "#FFEC99", "#EEBEFA"]
        /// "rounded" is the system's rounded font; any installed font's PostScript name works too.
        public var handFont = "rounded"
        public var codeFont = "SFMono-Regular"
    }

    public struct Browser: Codable, Equatable, Sendable {
        /// `%s` is replaced by the search terms.
        public var searchEngine = "https://duckduckgo.com/?q=%s"
        /// Empty = the built-in start page.
        public var newTabURL = ""
        public var userAgentSuffix = "Version/26.0 Safari/605.1.15"
        public var javaScriptEnabled = true
        public var revealDownloads = true
        public var allowsBackForwardSwipe = true
        /// Remember the text of each page (on this Mac only) so Search Tabs (⌘K) can search it.
        public var indexPageText = true
        /// Characters kept per page for searching.
        public var pageTextLimit = 20000
        /// Remember visited pages (on this Mac only) for address bar suggestions.
        public var keepHistory = true
        /// Pages remembered; the least visited go first.
        public var historyLimit = 5000
        /// Show open tabs and history under the address field while typing.
        public var addressSuggestions = true
        /// Complete what you type to an address you've been to ("wik" → "wikipedia.org").
        public var inlineCompletion = true
    }

    public struct Passwords: Codable, Equatable, Sendable {
        /// Offer to save passwords when you sign in, and fill them in when you click a sign-in field.
        public var enabled = true
        /// Ask for Touch ID or your Mac password before filling in or showing a password.
        public var requireAuthentication = true
        /// After you authenticate, fill in passwords without asking again for this long (0 = every time).
        public var stayUnlockedSeconds: Double = 60
        /// Offer a strong password on sign-up and change-password forms.
        public var suggestStrongPasswords = true
    }

    public struct Keyboard: Codable, Equatable, Sendable {
        /// Tool shortcuts (only while the canvas has focus). Separate several keys with spaces.
        public var tools: [String: String] = [
            "select": "v 1", "hand": "h", "rectangle": "r 2", "diamond": "d 3", "ellipse": "o 4",
            "arrow": "a 5", "line": "l 6", "pen": "p 7", "text": "t 8", "eraser": "e 0",
        ]
        /// Canvas-only keys (never stolen from web pages or text fields).
        public var canvas: [String: String] = [
            "navigateLeft": "opt+left", "navigateRight": "opt+right",
            "navigateUp": "opt+up", "navigateDown": "opt+down",
            "toggleToolLock": "q", "toggleGrid": "g", "showShortcuts": "shift+/",
            "zoomToFit": "shift+1", "zoomToSelection": "shift+2",
            "deleteSelection": "delete forwarddelete", "editSelection": "return", "deselect": "escape",
            "newChildTab": "tab", "toggleFocusMode": "f", "toggleMinimap": "m",
        ]
        /// Menu shortcuts. Use "" to remove one.
        public var menu: [String: String] = [
            "newCanvas": "cmd+n", "newPrivateCanvas": "cmd+shift+n", "newWindow": "", "newTab": "cmd+t",
            "newPrivateTab": "cmd+opt+shift+t", "newChildTab": "cmd+opt+t", "openLocation": "cmd+l",
            "closeCanvas": "cmd+shift+w", "closeWindow": "", "closeTab": "cmd+w", "reopenClosedTab": "cmd+shift+t",
            "reopenClosedCanvas": "", "moveTabToNewCanvas": "", "detachTab": "",
            "nextCanvas": "ctrl+tab", "previousCanvas": "ctrl+shift+tab", "moveCanvasToNewWindow": "", "mergeAllWindows": "",
            "toggleCanvasBar": "",
            "stopLoading": "cmd+.", "reloadFromOrigin": "cmd+opt+r",
            "goToParent": "cmd+opt+up", "goToChild": "cmd+opt+down",
            "goToPreviousSibling": "cmd+opt+left", "goToNextSibling": "cmd+opt+right",
            "goToPreviousTree": "cmd+ctrl+left", "goToNextTree": "cmd+ctrl+right",
            "goToNextUnread": "cmd+opt+u", "markAsUnread": "cmd+shift+u",
            "findTab": "cmd+k", "importCanvas": "cmd+shift+o", "exportCanvas": "cmd+shift+e", "duplicate": "cmd+d",
            "back": "cmd+[", "forward": "cmd+]", "reload": "cmd+r", "focusTab": "cmd+return",
            "fillWindow": "cmd+opt+f", "toggleChildren": "cmd+opt+.", "nextTab": "cmd+shift+]",
            "previousTab": "cmd+shift+[", "tidyUp": "cmd+opt+l", "bringToFront": "cmd+opt+]",
            "sendBehindTabs": "cmd+opt+[", "toggleSnapToGrid": "cmd+shift+'", "zoomIn": "cmd+=",
            "zoomOut": "cmd+-", "actualSize": "cmd+0", "zoomToFit": "cmd+shift+1",
            "zoomToSelection": "cmd+shift+2", "toggleGrid": "cmd+'", "toggleMinimap": "cmd+shift+m", "toggleToolbar": "cmd+ctrl+t",
            "pageZoomIn": "cmd+opt+=", "pageZoomOut": "cmd+opt+-", "pageZoomReset": "cmd+opt+0",
            "openSettings": "cmd+,", "reloadSettings": "cmd+shift+,",
            "group": "cmd+g", "ungroup": "cmd+shift+g", "labelTab": "cmd+opt+n",
            "copyAsExcalidraw": "cmd+shift+c", "exportExcalidraw": "", "toggleFocusMode": "cmd+shift+\\",
            "findInPage": "cmd+f", "findNext": "cmd+g", "findPrevious": "cmd+shift+g",
            "autoFillPassword": "cmd+opt+a", "showPasswords": "cmd+opt+p",
        ]
    }

    public struct Persistence: Codable, Equatable, Sendable {
        /// Seconds after the last change before the canvas is saved.
        public var autosaveDelay: Double = 0.4
        /// Seconds between backup snapshots while you work.
        public var backupInterval: Double = 300
        /// Most recent snapshots to keep.
        public var keepRecentBackups = 12
        /// Additionally keep the last snapshot of each of this many days.
        public var keepDailyBackups = 14
        /// Restore each tab's back/forward history and scroll position.
        public var restoreTabHistory = true
        /// How many closed tabs ⇧⌘T can bring back.
        public var rememberClosedTabs = 50
    }

    public struct Performance: Codable, Equatable, Sendable {
        /// Frame-time overlay in the corner of the window.
        public var showHUD = false
        public var reduceMotion: ReduceMotion = .system
    }
}

// MARK: - Option types

public enum ThemeMode: String, Codable, CaseIterable, Sendable { case system, light, dark }
public enum GridStyle: String, Codable, CaseIterable, Sendable { case dots, lines, none }
public enum EdgeStyle: String, Codable, CaseIterable, Sendable { case curved, elbow, straight }
public enum LayoutMode: String, Codable, CaseIterable, Sendable { case tree, mindmap, radial }
public enum LayoutDirection: String, Codable, CaseIterable, Sendable { case right, down, left, up }
public enum ParentAlignment: String, Codable, CaseIterable, Sendable { case center, start }
public enum SpawnPlacement: String, Codable, CaseIterable, Sendable { case nextToSiblings, nearParent }
public enum AutoLayout: String, Codable, CaseIterable, Sendable { case off, tree, all }
public enum SpawnFocus: String, Codable, CaseIterable, Sendable { case background, reveal, focus }
/// What focus mode does when a tab opens: show the canvas for a moment then focus the new tab
/// (`peek`), switch straight to it (`follow`), keep reading (`stay`), or go back to the canvas (`canvas`).
public enum FocusNewTab: String, Codable, CaseIterable, Sendable { case peek, follow, stay, canvas }
public enum ChildSize: String, Codable, CaseIterable, Sendable { case parent, `default` }
public enum MinimapVisibility: String, Codable, CaseIterable, Sendable { case always, auto, never }
public enum Corner: String, Codable, CaseIterable, Sendable { case topLeft, topRight, bottomLeft, bottomRight }
public enum ReduceMotion: String, Codable, CaseIterable, Sendable { case system, on, off }

/// On the canvas, which page a scroll over it scrolls: only the selected tab's (click a page to
/// scroll it, and scroll anywhere else to pan), or any page under the pointer.
public enum PageScrolling: String, Codable, CaseIterable, Sendable { case selected, any }

/// A color that differs between light and dark mode. Accepts `"#RRGGBB[AA]"` or `{ "light": …, "dark": … }`.
public struct ThemedColor: Codable, Equatable, Sendable {
    public var light: String
    public var dark: String

    public init(light: String, dark: String) {
        self.light = light
        self.dark = dark
    }

    public init(_ both: String) { self.init(light: both, dark: both) }

    private enum CodingKeys: String, CodingKey { case light, dark }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer().decode(String.self) {
            self.init(single)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(light: c.decode(String.self, forKey: .light), dark: c.decode(String.self, forKey: .dark))
    }
}

public extension AppConfig.Drawing {
    var defaultStyle: AnnotationStyle {
        AnnotationStyle(strokeColor: strokeColor, fillColor: fillColor == "none" ? nil : fillColor, fillStyle: fillStyle,
                        strokeWidth: strokeWidth, dash: strokeStyle, sloppiness: sloppiness,
                        fontFamily: fontFamily, fontSize: fontSize, opacity: opacity)
    }
}

public extension AppConfig.Tabs {
    var defaultSize: CGSize { CGSize(width: defaultWidth, height: defaultHeight) }
    var minimumSize: CGSize { CGSize(width: minWidth, height: minHeight) }
}

public extension AppConfig.Layout {
    var treeLayout: TreeLayout {
        TreeLayout(mode: mode, direction: direction, siblingGap: siblingGap, levelGap: levelGap,
                   treeGap: treeGap, parentAlignment: parentAlignment)
    }
}
