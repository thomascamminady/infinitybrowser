import Foundation

/// Generates the commented default config file. Every setting is documented here; a unit test
/// makes sure no setting is missing and that the file parses back to exactly the defaults.
public enum ConfigTemplate {
    public static let header = """
    // Infinity Browser configuration
    //
    // This file is JSON with comments. Delete anything you don't want to change: missing
    // settings use their defaults. Changes apply as soon as you save.
    // Colors are "#RRGGBB" or "#RRGGBBAA"; themed colors take { "light": …, "dark": … } or one color for both.
    // Shortcuts look like "cmd+shift+k", "opt+left", "q"; "" removes a shortcut.
    """

    public static let sectionDocs: [String: String] = [
        "appearance": "Window and canvas look",
        "grid": "Background grid",
        "tabs": "Tabs (web pages on the canvas)",
        "edges": "Connections between parent and child tabs",
        "groups": "Groups: named regions around tabs and drawings (⌘G)",
        "focusMode": "Focus mode: one tab fills the window like a normal browser tab (⇧⌘\\, or double-click a tab's header)",
        "layout": "Automatic layout (Tidy Up)",
        "spawn": "How new child tabs appear",
        "camera": "Panning and zooming",
        "snapping": "Alignment while dragging",
        "minimap": "Overview map",
        "drawing": "Defaults for drawings and notes",
        "browser": "Web browsing",
        "passwords": "Saved passwords (encrypted on this Mac; the key is in your keychain)",
        "keyboard": "Keyboard shortcuts",
        "persistence": "Saving, backups and session restore",
        "performance": "Performance and motion",
    ]

    public static let docs: [String: String] = [
        "appearance.theme": #""system" | "light" | "dark""#,
        "appearance.accentColor": #""system" or a color"#,
        "appearance.canvasBackground": "canvas color",
        "appearance.showToolbar": "floating tool bar at the top",
        "appearance.showZoomControls": "zoom and undo controls at the bottom left",
        "appearance.showTreeBar": "the canvas's trees at the bottom, to go from one to another (with two or more)",
        "appearance.floatingPanelCornerRadius": "corner radius of floating panels",

        "grid.style": #""dots" | "lines" | "none""#,
        "grid.size": "grid spacing in canvas units",
        "grid.minScreenSpacing": "the grid gets coarser when lines would be closer than this on screen",
        "grid.dotSize": "dot diameter in screen points",
        "grid.color": "grid color",

        "tabs.defaultWidth": "size of new tabs",
        "tabs.defaultHeight": "",
        "tabs.minWidth": "smallest size when resizing",
        "tabs.minHeight": "",
        "tabs.cornerRadius": "",
        "tabs.headerHeight": "height of the address bar strip",
        "tabs.shadow": "drop shadow under tabs",
        "tabs.shadowOpacity": "0…1",
        "tabs.showTitles": "page titles floating above tabs",
        "tabs.titleFontSize": "",
        "tabs.lazyLoadMargin": "tabs further than this (screen points) off screen are not loaded until you get close",
        "tabs.lazyLoad": "only load restored tabs when they come into view",
        "tabs.lazyLoadMinZoom": "tabs never opened yet stay unloaded while zoomed out further than this",
        "tabs.maxLiveTabs": "keep at most this many pages loaded; others are hibernated (snapshot kept, history restored on return). 0 = never",
        "tabs.hibernateAfterSeconds": "a tab must be off screen this long before it can be hibernated",
        "tabs.loadsPerFrame": "how many tabs may start loading per frame, nearest first (higher = faster restore, more stutter)",
        "tabs.defaultPageZoom": "page zoom of new tabs (1 = 100%)",
        "tabs.snapshotBelowZoom": "below this zoom pages show as still snapshots, which is much faster with many tabs (0 = always live)",

        "edges.style": #""curved" | "elbow" | "straight""#,
        "edges.width": "line width in canvas units",
        "edges.minScreenWidth": "never thinner than this on screen",
        "edges.color": "used when colorByTree is off",
        "edges.colorByTree": "give every tree its own color",
        "edges.treePalette": "colors used for trees, in order",
        "edges.treeColorOpacity": "0…1",
        "edges.arrowheads": "arrowhead at the child end",
        "edges.endpointDots": "small dots where edges meet tabs",
        "edges.highlightSelection": "emphasize the path from the selected tab to its root",
        "edges.cornerRadius": "rounding of elbow edges",
        "edges.spreadEnds": "edges sharing a side of a tab fan out along it, so they don't overlap where they leave it",
        "edges.followLayoutDirection": "connect along layout.direction whenever a child lies that way (a column of children isn't wired through its siblings)",

        "layout.mode": #""tree" | "mindmap" (children on both sides) | "radial" (rings around the root)"#,
        "layout.direction": #""right" | "down" | "left" | "up" (tree mode)"#,
        "layout.siblingGap": "space between siblings",
        "layout.levelGap": "space between a tab and its children",
        "layout.treeGap": "space between separate trees",
        "layout.parentAlignment": #""center" (parent centered on its children) | "start" (aligned with the first child)"#,
        "layout.animate": "",
        "layout.animationDuration": "seconds",
        "layout.followCamera": "move the camera to keep the tidied tree in view",

        "spawn.placement": #""nextToSiblings" (follows the layout direction) | "nearParent" (closest free spot)"#,
        "spawn.autoLayout": #""off" | "tree" (re-layout that tree) | "all" — after a child tab opens"#,
        "spawn.commandClick": #"⌘-clicked links and Open Link in New Tab: "background" | "reveal" (pan to it) | "focus" (zoom to it)"#,
        "spawn.newWindowLinks": "target=_blank links and window.open(), same options",
        "spawn.reuseOpenLinks": "⌘-clicking a link the page already opened goes back to that tab (unread again) instead of a copy",
        "spawn.childSize": #""parent" (same size as the parent) | "default""#,
        "spawn.animate": "new tabs grow out of their parent",
        "spawn.animationDuration": "seconds",

        "camera.minZoom": "",
        "camera.maxZoom": "",
        "camera.zoomStep": "factor for ⌘= / ⌘− and the zoom buttons",
        "camera.pinchSensitivity": "",
        "camera.scrollZoomSensitivity": "⌘-scroll zoom speed",
        "camera.panCanvasBelowZoom": "below this zoom, scrolling over a page pans the canvas instead",
        "camera.pageScrolling": #"pages that scrolling reaches on the canvas: "selected" (click a page to scroll it; elsewhere scrolling pans) | "any""#,
        "camera.flyDuration": "seconds for camera moves (0 = jump)",
        "camera.focusPadding": "margin around a focused tab, in screen points",
        "camera.focusMaxZoom": "focusing a tab never zooms in further than this",
        "camera.fitPadding": "margin for zoom to fit",
        "camera.autoscroll": "pan when dragging near the window edge",

        "snapping.smartGuides": "align to nearby edges and centers while dragging (hold ⌥ to skip)",
        "snapping.threshold": "screen points",
        "snapping.snapToGrid": "",
        "snapping.guideColor": "",

        "groups.padding": "space between a group's border and its contents",
        "groups.cornerRadius": "",
        "groups.fillOpacity": "tint inside a group (0–1)",
        "groups.borderOpacity": "",
        "groups.borderWidth": "screen points",
        "groups.titleFontSize": "",
        "groups.defaultTitle": "title of a new group",
        "groups.childrenJoinParentGroup": "tabs opened from a grouped tab join its group",
        "groups.defaultColor": #""auto" (next palette color), "none" or a color"#,
        "focusMode.newTabs": #"tabs opened in front: "peek" (show the canvas, then the new tab) | "follow" | "stay" | "canvas""#,
        "focusMode.backgroundTabs": #"tabs opened in the background (⌘-click): "stay" | "peek" | "follow" | "canvas""#,
        "focusMode.peekSeconds": "how long a peek shows the canvas",
        "focusMode.animationDuration": "seconds; 0 switches instantly",
        "focusMode.doubleClickHeader": "double-clicking a tab (its header, its title, or the tab itself when zoomed out) fills the window with it (false: zooms to the tab)",
        "focusMode.pinch": "pinch in to leave focus mode; keep pinching out on a tab that fills the window to enter it",
        "focusMode.showTreeBar": "bar above the page with the tab's parents and children",
        "focusMode.restoreOnLaunch": "reopen in focus mode if the app was quit in it",
        "minimap.visibility": #""always" | "auto" (only when something is off screen) | "never". Hiding it with M or its × is remembered; "never" hides it for good"#,
        "minimap.position": #""topLeft" | "topRight" | "bottomLeft" | "bottomRight""#,
        "minimap.width": "",
        "minimap.height": "",
        "minimap.showEdges": "",
        "minimap.showDrawings": "",
        "minimap.colorByTree": "",
        "minimap.showLabels": "titles of large tabs",
        "minimap.opacity": "",

        "drawing.strokeColor": #""ink" (adapts to light/dark) or a color"#,
        "drawing.fillColor": #""none" or a color"#,
        "drawing.fillStyle": #""hachure" | "crossHatch" | "solid""#,
        "drawing.strokeWidth": "",
        "drawing.strokeStyle": #""solid" | "dashed" | "dotted""#,
        "drawing.sloppiness": "0 architect, 1 artist, 2 cartoonist",
        "drawing.fontFamily": #""hand" | "normal" | "code""#,
        "drawing.fontSize": "",
        "drawing.opacity": "",
        "drawing.scaleWithZoom": "drawings made while zoomed out look the same size on screen",
        "drawing.keepToolActive": "stay on the drawing tool after each shape",
        "drawing.attachToTabs": "a drawing on or beside a tab moves, hides and closes with it; arrows between tabs stretch",
        "drawing.attachDistance": "how near a tab a drawing must be to belong to it (canvas points)",
        "drawing.ink": #"the "ink" color"#,
        "drawing.strokePalette": "colors in the style panel",
        "drawing.fillPalette": "",
        "drawing.handFont": #"font for the "hand" style: "rounded" (the system's rounded font) or a PostScript name, e.g. "ChalkboardSE-Regular""#,
        "drawing.codeFont": "",

        "browser.searchEngine": "%s is replaced by your search",
        "browser.newTabURL": #""" = built-in start page"#,
        "browser.userAgentSuffix": "appended to the WebKit user agent",
        "browser.javaScriptEnabled": "",
        "browser.revealDownloads": "show finished downloads in Finder",
        "browser.allowsBackForwardSwipe": "two-finger swipe for back/forward inside a page",
        "browser.indexPageText": "remember each page's text (stored only on this Mac, next to the canvas) so Search Tabs (⌘K) can search it",
        "browser.pageTextLimit": "characters kept per page for searching (1000–200000)",
        "browser.keepHistory": "remember visited pages (stored only on this Mac, next to the canvas) for address bar suggestions",
        "browser.historyLimit": "pages remembered (100–100000); the least visited are dropped first",
        "browser.addressSuggestions": "show open tabs and history under the address field while typing",
        "browser.inlineCompletion": "complete what you type to an address you've visited (\"wik\" → \"wikipedia.org\")",
        "passwords.enabled": "offer to save passwords when you sign in, and fill them in when you click a sign-in field",
        "passwords.requireAuthentication": "ask for Touch ID or your Mac password before filling in or showing a password",
        "passwords.stayUnlockedSeconds": "after you authenticate, fill in without asking again for this many seconds (0 = every time, up to 3600)",
        "passwords.suggestStrongPasswords": "offer a strong password on sign-up and change-password forms",

        "keyboard.tools": "only while the canvas has focus; several keys separated by spaces",
        "keyboard.canvas": "only while the canvas has focus. navigateLeft/Right/Up/Down walk the tree in that direction on screen: towards the parent, a child or a sibling, depending on layout.direction. toggleFocusMode fills the window with the selected tab",
        "keyboard.menu": "menu bar shortcuts",

        "persistence.autosaveDelay": "seconds after the last change before saving",
        "persistence.backupInterval": "seconds between backup snapshots",
        "persistence.keepRecentBackups": "most recent snapshots to keep",
        "persistence.keepDailyBackups": "also keep one snapshot per day for this many days",
        "persistence.restoreTabHistory": "restore back/forward history and scroll position of every tab",
        "persistence.rememberClosedTabs": "how many closed tabs ⇧⌘T can reopen",

        "performance.showHUD": "frame-time overlay",
        "performance.reduceMotion": #""system" | "on" | "off""#,
    ]

    /// The full default config file.
    public static func render(_ config: AppConfig = .default) -> String {
        guard let object = try? ConfigLoader.jsonObject(of: config) else { return "{}" }
        var lines = header.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        lines.append("{")
        let sections = Mirror(reflecting: config).children.compactMap(\.label)
        for (sectionIndex, section) in sections.enumerated() {
            guard let values = object[section] as? [String: Any] else { continue }
            lines.append("")
            lines.append("  // \(sectionDocs[section] ?? section)")
            lines.append("  \"\(section)\": {")
            let sectionMirror = Mirror(reflecting: Mirror(reflecting: config).children.first { $0.label == section }!.value)
            let keys = sectionMirror.children.compactMap(\.label).filter { values[$0] != nil }
            for (keyIndex, key) in keys.enumerated() {
                let comment = docs["\(section).\(key)"] ?? ""
                if !comment.isEmpty { lines.append("    // \(comment)") }
                let comma = keyIndex == keys.count - 1 ? "" : ","
                lines.append("    \"\(key)\": \(format(values[key]!, indent: 4))\(comma)")
            }
            lines.append("  }" + (sectionIndex == sections.count - 1 ? "" : ","))
        }
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }

    static func format(_ value: Any, indent: Int) -> String {
        if let dictionary = value as? [String: Any] {
            let pad = String(repeating: " ", count: indent + 2)
            let entries = dictionary.keys.sorted().map { "\(pad)\"\($0)\": \(format(dictionary[$0]!, indent: indent + 2))" }
            return "{\n" + entries.joined(separator: ",\n") + "\n" + String(repeating: " ", count: indent) + "}"
        }
        if let array = value as? [Any] {
            return "[" + array.map { format($0, indent: indent) }.joined(separator: ", ") + "]"
        }
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
