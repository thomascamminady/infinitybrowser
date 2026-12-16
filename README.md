<p align="center"><img src="docs/icon.png" width="128" alt="Infinity Browser icon"></p>

<h1 align="center">Infinity Browser</h1>

<p align="center">
A native macOS browser where every tab is a node in a tree, laid out on an infinite canvas,<br>
with Excalidraw-style drawing, groups and notes right next to your pages.
</p>

<p align="center">
<img src="docs/images/canvas.png" alt="The canvas zoomed out: a tree of Wikipedia tabs joined by edges, a green group around two of them, a handwritten note with an arrow, a circled note, and the minimap in the corner">
</p>

> **Credit where it's due:** this project is a homage to and was directly inspired by
> **[Canvas browser](https://canvasbrowser.io)** (*"Your canvas, your internet"*) by
> [@joaodmj](https://x.com/joaodmj). If you like the idea, go join their waitlist.
> Infinity Browser is an independent, open-source re-imagining and is not affiliated with Canvas browser.

---

## See it

<p align="center">
<img src="docs/images/demo.gif" width="800" alt="Opening a child tab from Binary search tree: the address bar completes to the Heap article, the page loads next to its parent, and Zoom to Fit shows the whole tree">
</p>

<p align="center"><em>Open a child tab, let the address bar finish the address, and the tree grows.</em></p>

<table>
<tr>
<td width="62%"><img src="docs/images/focus-mode.png" alt="Focus mode: the Spanning tree article fills the window, with its parents and children in the title bar"></td>
<td width="38%"><img src="docs/images/find-tab.png" alt="Find Tab searching for greedy: Kruskal's and Prim's algorithm tabs, with the matching text shown under each"></td>
</tr>
<tr>
<td align="center"><em>Focus mode: one page fills the window; the title bar shows where it sits in the tree.</em></td>
<td align="center"><em>⌘K searches the text of every page, not just titles.</em></td>
</tr>
</table>

---

## What it does

- **Tabs are nodes, links are edges.** ⌘-click a link (or follow a `target="_blank"` link,
  `window.open()`, or *Open Link in New Tab*) and the page opens as a **child tab** next to its
  parent, connected by an edge. ⌘-click and *Open Link in New Tab* open it behind you
  (`spawn.commandClick`); a page's own new-window links come to the front. Drag the **⊕** handle beside a tab to open a new child exactly
  where you drop it, or drop it on another tab to connect the two. Your browsing becomes a visible tree.
  Edges leaving the same side of a tab fan out in order so they don't overlap or cross, follow the
  layout direction, and with `"style": "elbow"` share one trunk like an org chart.
- **Focus mode.** Press **F**, double-click a tab, press **⇧⌘\\**, or keep pinching out on a tab that
  fills the window: the page fills the window at 100%, like a tab in Safari, with a slim bar in the
  title bar. Nothing on the canvas gets in the way while you read.
- **Canvas › trees › tabs.** The focus bar shows where the page sits: the canvas (click to go back
  to it), then every tree on the canvas as a chip in its tree color, named after its first tab. The
  tree you're in opens up to show the page's parents, the page and its children, like a tab group.
  Click another tree to jump back to the tab you last read there (⌃⌘← / ⌃⌘→ step through them).
  Drag a tree chip, or any tab chip with its children, onto a canvas tab to move it to that canvas;
  right-click one for Zoom to Tree, Move to Canvas and Close Tree. On the canvas the same tree
  chips sit at the bottom (with two trees or more), the one you're in highlighted.
  When a page opens a new tab, the canvas **peeks** in for a moment so you see the tree grow, then
  the new tab fills the window. Pinch in (or ⇧⌘\\ again) to go back to the canvas.
- **Unread tabs.** A link you open in the background (⌘-click, or while you stay in focus mode)
  is unread until you go to it, as in Mail: a blue dot on its title, its chip and in ⌘K, a count
  on its tree's chip, and on the canvas an arrow at the window's edge for each unread tab of your
  tree that is off screen. **⌥⌘U** goes to the next unread tab — the pages opened from the one
  you're on first — and Back retraces your steps. **⇧⌘U** marks a tab unread to keep it for later;
  right-click a tree chip for Mark All as Read. ⌘-click a link the page already opened and you get
  that tab back, unread again, not a second copy (`spawn.reuseOpenLinks`).
- **Get around the tree.** ⌥⌘↑ goes to a tab's parent, ⌥⌘↓ to its child, ⌥⌘← / ⌥⌘→ to its
  siblings, on the canvas and in focus mode. Right-click a tab ▸ **Go To** lists its parent,
  children and siblings, and before you type, ⌘K lists them right after the tab you were just on.
- **Canvases are groups of tabs.** A window holds several canvases, each with its own tabs,
  drawings and groups. File ▸ **New Canvas** (⌘N) adds one, and the **canvas bar** appears in the
  title bar beside the traffic lights, one tab per canvas, like a browser's tab bar one level up.
  Click a canvas tab to switch (or ⌃⇥ / ⌃⇧⇥, ⌘1 … ⌘9), double-click it to rename the canvas, drag
  it to reorder or into another window's bar, and × closes it. Pages in the canvases behind keep
  their place and go to sleep when idle.
- **Sorting tabs into canvases.** Drag a tab up onto a canvas tab to move it there, with every tab
  below it; drop it on **+** for a new canvas. Or right-click it ▸ **Move to Canvas** ▸ New Canvas,
  New Private Canvas or any open canvas. Moved tabs keep their back/forward history and land beside
  what's already there; the canvas they went to lights up while you stay where you are, so you can
  sort one tab after another. *Open Link in New Canvas* opens a link in one.
- **Windows and history.** Window ▸ **Move Canvas to New Window** gives a canvas a window of its
  own, **Merge All Windows** brings them back together, and File ▸ **New Window** starts one.
  Closing a canvas keeps it under History ▸ **Recently Closed Canvases** (an empty one is just
  deleted), and the windows and canvases open when you quit come back at launch. History and
  settings are shared by every canvas. The menus are named and arranged as in Safari.
- **Private tabs and canvases.** File ▸ **New Private Tab** (⌥⇧⌘T, or *Open Link in New Private
  Tab*) opens a tab with its own throwaway cookies and storage, marked with glasses and an indigo
  header; links opened from it stay private. It's never saved: not in the canvas file, the history,
  the search index or Passwords, so when you quit it's simply gone from the canvas while everything
  else stays. **New Private Canvas** (⇧⌘N) is a whole canvas like that, tinted indigo in the canvas
  bar and gone when you close it; tabs moved into it become private.
  All private tabs share one session, which ends (signing you out) when the last one closes.
- **Out of the way.** The chevron at the end of the toolbar (or View ▸ **Minimize Toolbar**, ⌃⌘T)
  shrinks it to a small button showing the current tool; click it to bring the toolbar back. The
  window has no title bar, so double-clicking the empty strip along the top does what double-clicking
  a title bar does (fill the screen, or minimize, as set in System Settings ▸ Desktop & Dock).
- **Infinite canvas.** Pan with two-finger scroll, space-drag or the hand tool; pinch or ⌘-scroll to
  zoom from 4% to 400%. Pages are live `WKWebView`s that keep their layout at every zoom level.
  Scrolling pans wherever you start it, over pages too, except over the selected tab: click a page
  to scroll it. A pan keeps panning when a page slides under the pointer, and a page you're
  scrolling keeps scrolling (`camera.pageScrolling: "any"` lets every page under the pointer scroll).
- **Back goes back to where you were.** ⌘[ (or the mouse's back button, or a tab's ‹) goes back a
  page, and at a tab's first page, back to the tab you were on before: the one you opened it from,
  or the one you jumped from with ⌘K, a tree or the arrows. ⌘] comes forward again. Hover ‹ to see
  which tab it goes to. ⌘K lists the tab you were just on first, so ⌘K Return switches back and
  forth.
- **Labels, colors and groups.** Give a tab a short label (⌥⌘N) and a color; a root tab's color
  colors its whole tree. Select tabs and drawings and press ⌘G to put them in a named, tinted
  **group**; groups nest, move as one, and new tabs opened from a grouped tab join its group.
- **Excalidraw-style drawing.** Rectangles, diamonds, ellipses, arrows, lines, freehand ink and
  text, with a hand-drawn look (adjustable *sloppiness*), hachure / cross-hatch / solid fills,
  stroke styles, hand-drawn / normal / code fonts, opacity and labels inside shapes, above or
  behind tabs.
- **Drawings belong to their tab.** A note, circle or arrow drawn on or beside a tab moves with it:
  when you drag the tab, Tidy Up, or a new tab pushes it aside. It goes along to another canvas,
  hides while the tab is folded away, and closes with the tab (⇧⌘T brings both back). An arrow
  from one tab to another stretches between them. While you drag or draw, a dashed outline shows
  the tab it will belong to. Selecting a drawing outlines its tab. A drawing around several tabs
  belongs to none: group the tabs to keep it with them. Right-click ▸ **Detach** keeps one in
  place. Older canvases get their drawings attached the first time they open.
- **Real Excalidraw interop.** Copy shapes in [excalidraw.com](https://excalidraw.com) and paste
  them onto the canvas, or **Copy as Excalidraw** (⇧⌘C) and paste into Excalidraw. Open and save
  `.excalidraw` files (or drop them onto the canvas): tabs become linked cards, groups become
  frames, and both come back as tabs and groups when re-imported.
- **Arrange things.** Smart alignment guides while dragging (hold ⌥ to disable), snap-to-grid,
  align & distribute, and **Tidy Up**: an animated automatic layout (tree, mind map or radial,
  in any direction), of everything or just the selected trees, which push other trees aside rather
  than land on them. Optionally re-layout the tree every time a child opens.
- **Find anything.** ⌘K searches titles, addresses, labels, group names and the text of every
  page (sleeping tabs included), shows where the words appear, and flies the camera there. A tab
  found by its text opens with find in page already on the words. ⌘F finds in the current page
  (⌘G / ⇧⌘G or Return / ⇧Return step through the matches, "3 of 39"). The minimap shows the whole
  canvas, with the same edges, colors and groups as the canvas. Hide it with **M**, the × on it or
  the map button by the zoom controls; it stays hidden until you show it again.
- **An address bar that knows where you've been.** Typing completes to the sites you visit most
  ("wik" → wikipedia.org, "en.wikipedia.org/wiki/L" → the page) and lists matching open tabs and
  history by address or title words. ↑↓ pick, Return opens, Escape drops the completion. An open
  tab offers **Switch to Tab**, which flies there and closes the blank tab you were typing in.
- **Passwords.** Sign in and the browser offers to save the password; click a sign-in field later
  and pick the login (Touch ID or your Mac password first). Sign-up and change-password forms get a
  **strong password** that is saved when you send the form. App menu ▸ **Passwords…** (⌥⌘P) lists
  them to search, edit, copy or delete, and imports the CSV that Apple Passwords, Safari, Chrome,
  Firefox, 1Password, Bitwarden or LastPass export (and exports one for them). Passwords are
  encrypted on this Mac with a key kept in your keychain, and only https pages get them. macOS has
  no public way for other browsers to read Apple Passwords (Chrome and Edge use Apple's own
  extension), and iCloud Keychain passkeys need an entitlement Apple grants to signed browsers, so
  this is a store of its own; importing is the bridge.
- **Nothing gets lost.** The canvas autosaves in the background with atomic writes, keeps rolling
  and daily backups (File ▸ Restore from Backup), recovers from a damaged file automatically, restores
  every tab's back/forward history and scroll position, and ⇧⌘T reopens closed tabs together with
  their children and group.
- **One config file for everything.** `~/.config/infinitybrowser/config.json` (JSON with comments)
  controls appearance, grid, tabs, edges, groups, focus mode, layout, spawning, camera, snapping,
  minimap, drawing defaults, browsing, **every keyboard shortcut**, persistence and performance.
  Changes apply as soon as you save; mistakes are reported in the window and fall back to defaults.
- **Fast.** Off-screen tabs load lazily (nearest first, a few per frame); until a page has drawn,
  its tab shows the site and the page's title, so even a zoomed-out overview reads. Far-away tabs
  **hibernate** to free memory and come back with their history, zoomed-out tabs are shown as
  snapshots, the minimap and shadows are cached bitmaps, and saving happens off the main thread.
- **Accessible.** VoiceOver labels for tools, tabs, groups and controls; announcements for focus
  mode; respects *Reduce Motion* and *Increase Contrast*; everything is reachable from the keyboard
  and the menu bar.
- **Private by default.** No accounts, no telemetry, no sync: passwords and history never leave this Mac. The canvas is a JSON file in the app's sandbox;
  searches go to DuckDuckGo (configurable).

It does **not** reimplement a browser engine. It is a thin, native AppKit/SwiftUI shell around
WebKit, so pages behave exactly like they do in Safari.

## Keyboard shortcuts

Press **?** in the app for the full cheat sheet. Every shortcut can be changed in the config file.

| Tabs | | Canvas | |
|---|---|---|---|
| New canvas · private canvas | ⌘N · ⇧⌘N | Pan | scroll · space-drag · H |
| New tab · child tab | ⌘T · ⌥⌘T | | |
| Open link as child | ⌘-click (⇧⌘-click to jump) | Zoom | pinch · ⌘-scroll · ⌘= / ⌘− |
| **Focus mode** | F · ⇧⌘\\ · double-click a tab · pinch | Fit all / selection | ⇧1 · ⇧2 |
| Go to parent · child | ⌥⌘↑ · ⌥⌘↓ | Walk the tree | ⌥ + arrows |
| Go to previous · next sibling | ⌥⌘← · ⌥⌘→ | Previous · next tree | ⌃⌘← · ⌃⌘→ |
| Zoom to tab | ⌘↩ | Tidy up | ⌥⌘L |
| Address bar | ⌘L | Grid / snap | G · ⇧⌘' |
| Search tabs (titles and page text) | ⌘K | Show · hide minimap | M · ⇧⌘M |
| Zoom the window | double-click the top strip | Minimize · expand toolbar | ⌃⌘T |
| Find in page · next · previous | ⌘F · ⌘G · ⇧⌘G | | |
| Label tab | ⌥⌘N | Group / ungroup | ⌘G · ⇧⌘G (when not finding) |
| Reopen closed tab | ⇧⌘T | Copy as Excalidraw | ⇧⌘C |
| Close canvas (kept in History) | ⇧⌘W | Next · previous canvas | ⌃⇥ · ⌃⇧⇥ · ⌘1 … ⌘9 |
| New private tab | ⌥⇧⌘T | | |
| AutoFill password · Passwords | ⌥⌘A · ⌥⌘P | | |

| Drawing | | Editing | |
|---|---|---|---|
| Select / Hand | V · H | Undo / Redo | ⌘Z · ⇧⌘Z |
| Rectangle / Diamond / Ellipse | R · D · O | Copy / Paste / Duplicate | ⌘C · ⌘V · ⌘D |
| Arrow / Line / Draw | A · L · P | Delete | ⌫ |
| Text | T · double-click canvas | Nudge | arrows (⇧ for big steps) |
| Eraser | E | Above / behind tabs | ⌥⌘] · ⌥⌘[ |
| Keep tool active | Q | Square / straight angles | hold ⇧ |

Single-key shortcuts only apply while the canvas has focus, so typing into web pages is never hijacked.
In focus mode, ⌘= / ⌘− / ⌘0 zoom the page, as in any browser.

## Configuration

Settings ▸ **Open Settings** (⌘,) creates `~/.config/infinitybrowser/config.json` with every
setting and its default, documented inline. Delete anything you don't want to change. A few examples:

```jsonc
{
  "edges": { "style": "elbow", "arrowheads": true },          // curved | elbow | straight
  "layout": { "mode": "mindmap", "direction": "down" },       // tree | mindmap | radial
  "spawn": { "autoLayout": "tree", "commandClick": "reveal" },
  "focusMode": { "newTabs": "follow", "backgroundTabs": "stay" }, // peek | follow | stay | canvas
  "tabs": { "maxLiveTabs": 25, "hibernateAfterSeconds": 300 },
  "keyboard": { "menu": { "toggleFocusMode": "cmd+return", "focusTab": "" } }
}
```

## Where your data lives

| What | Where |
|---|---|
| Config | `~/.config/infinitybrowser/config.json` |
| Canvas | `~/Library/Containers/io.github.thomascamminady.InfinityBrowser/Data/Library/Application Support/InfinityBrowser/canvas.json` |
| Other canvases | `Canvases/<id>/canvas.json` next to it, each with its own backups and tab history; `Canvases.json` lists them by name and which were open. Private tabs and canvases are never written here. |
| Backups, tab history | the `Backups` and `Sessions` folders next to it (File ▸ Show Canvas Data in Finder) |
| Page text for search | `PageText.json` next to it; set `"browser": { "indexPageText": false }` to turn it off and delete it |
| Saved passwords | `Passwords.vault` next to it, encrypted (AES-GCM). The key is the "Infinity Browser Passwords" item in your login keychain; builds that aren't signed get asked once after an update whether they may use it (choose Always Allow). Runs with `INFINITYBROWSER_DATA_DIR` keep the key in that folder instead |
| Browsing history | `History.json` next to it, shared by every window (address, title, visit count, last visit; at most `historyLimit` pages). History ▸ **Clear History…** empties it and the page text; `"keepHistory": false` stops recording and deletes it |

## Building and testing

Requirements: macOS 26 or later, Xcode 26 or later. `make help` lists everything.

```bash
make run        # build (Debug) and launch
make test       # core tests (swift test) and app tests (xcodebuild test)
make bench      # core benchmark: layout, routing, encoding at 100–5000 tabs
make bench-app  # rendering benchmark in the real app (TABS=300), writes build/benchmark.json
make icon       # re-render the ∞ app icon
```

The project file is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`make project`). CI runs both test suites on every push; every push to `main` also builds the app
(downloadable from the workflow run), and pushing a `v*` tag publishes a GitHub release with a zipped app.

The pictures above show a demo canvas you can make yourself. The app is sandboxed, so put it inside
the app's container and point the app at it:

```bash
DEMO=~/Library/Containers/io.github.thomascamminady.InfinityBrowser/Data/tmp/demo
swift run --package-path CanvasCore CanvasBench --demo "$DEMO"
INFINITYBROWSER_DATA_DIR="$DEMO" build/DerivedData/Build/Products/Debug/InfinityBrowser.app/Contents/MacOS/InfinityBrowser
```

### Performance

`make bench-app` opens a scratch canvas with N tabs, drives pan, zoom, overview, drag and tidy-up
phases, and reports frames per second and per-frame work. On an Apple-silicon MacBook (Release build):

| Phase | 300 tabs: fps · work p50 | 1000 tabs: fps · work p50 |
|---|---|---|
| Pan at 100% | 89 · 5.9 ms | 59 · 9.3 ms |
| Zoom in and out | 56 · 8.6 ms | 27 · 9.8 ms |
| Pan zoomed out (overview) | 63 · 11.6 ms | 41 · 20.9 ms |
| Drag a tab | 90 · 7.0 ms | 56 · 14.6 ms |

## How it is built

```
CanvasCore/              Swift package, no UI: pure, unit-tested logic
  Camera.swift           world ↔ screen transforms, zoom around a point, fit & fly-to
  Document.swift         tabs, drawings, closed-tab history; tolerant Codable document
  Library.swift          the list of canvases (windows): names, which are open, recently closed
  Tree.swift, Layout…    tree queries, collapse, tidy layouts (tree, mind map, radial)
  Edges.swift, Spawn…    edge routing, where new tabs go, minimap projection
  Groups.swift           nested groups, bounds, pruning
  Attachments.swift      which tab a drawing belongs to, and how it follows the tab
  Excalidraw.swift       .excalidraw / clipboard import and export
  Passwords.swift        saved logins, which hosts share them, CSV import/export, strong passwords, sealing
  Hibernation.swift      which tabs to unload
  Config/                the config model, loader (JSONC, deep merge), validation, template
  Persistence…           atomic saves, backups, recovery
  Sketch.swift           seeded rough.js-style hand-drawn paths and fills
CanvasBench/             command-line benchmark of the core
InfinityBrowser/
  Store/                 Browser (windows, shared history) and one @Observable CanvasStore per window:
                         document, camera, selection, undo, focus mode, autosave
  Canvas/                AppKit: CanvasView (grid, edges, gestures, animation), NodeView (WKWebView tab),
                         OverlayView (drawings, labels, selection), menus, drag & drop,
                         PasswordAutoFill (the sign-in script, in its own content world)
  UI/                    SwiftUI chrome: toolbar, focus bar, style panel, minimap, tab switcher, help,
                         Passwords window
```

Each tab is an `NSView` whose **bounds** are the tab's size in canvas units and whose **frame** is
its on-screen rectangle, so AppKit scales the live web view without WebKit re-laying out the page
while you zoom. In focus mode the bounds become the window's size, so the page lays out at 100%.

See [docs/EXPLORATION.md](docs/EXPLORATION.md) for similar projects and the design options considered.

## Acknowledgements

- [Canvas browser](https://canvasbrowser.io) by [@joaodmj](https://x.com/joaodmj), for the idea and the inspiration.
- [Excalidraw](https://excalidraw.com) and [rough.js](https://roughjs.com), for the hand-drawn aesthetic and
  interaction model that the drawing tools follow. No code is shared; the sketch renderer is a
  small independent implementation, and the `.excalidraw` support follows the public file format.

## License

[MIT](LICENSE)
