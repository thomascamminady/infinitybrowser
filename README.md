<p align="center"><img src="docs/icon.png" width="128" alt="Infinity Browser icon"></p>

<h1 align="center">Infinity Browser</h1>

<p align="center">
A native macOS browser where every tab is a node in a tree, laid out on an infinite canvas —<br>
with Excalidraw-style drawing, arrows and notes right next to your pages.
</p>

> **Credit where it's due:** this project is a homage to and was directly inspired by
> **[Canvas browser](https://canvasbrowser.io)** — *"Your canvas, your internet"* — by
> [@joaodmj](https://x.com/joaodmj). If you like the idea, go join their waitlist.
> Infinity Browser is an independent, open-source re-imagining and is not affiliated with Canvas browser.

---

## What it does

- **Tabs are nodes, links are edges.** ⌘-click a link (or follow a `target="_blank"` link,
  `window.open()`, or *Open Link in New Window*) and the page opens as a **child tab** to the
  right of its parent, connected by a curved edge. Your browsing history becomes a visible tree.
- **Infinite canvas.** Pan with two-finger scroll, space-drag or the hand tool; pinch or ⌘-scroll to
  zoom from 4% to 400%. Pages are real, live `WKWebView`s that keep their layout at every zoom level.
- **Excalidraw-style annotations.** Rectangles, diamonds, ellipses, arrows, lines, freehand ink and
  text, with a hand-drawn look (adjustable *sloppiness*), hachure / cross-hatch / solid fills,
  stroke widths and styles, hand-drawn / normal / code fonts, opacity, and labels inside shapes.
  Drawings can sit above or behind tabs.
- **Arrange things.** Drag tabs by their header or floating title, resize from the corners,
  smart alignment guides while dragging (hold ⌥ to disable), snap-to-grid, align & distribute,
  and **Tidy Up** — an animated, automatic left-to-right tree layout.
- **Tree tools.** Collapse/expand a tab's children, select a whole subtree, detach a tab from its
  parent, close a tab with or without its children.
- **Find anything.** ⌘K opens a quick switcher that searches tab titles and addresses and flies
  the camera there; a minimap shows the whole canvas and can be dragged to navigate.
- **Feels native.** Undo/redo for everything, copy/paste (paste a link → new tab, paste text →
  note), drag links onto the canvas, context menus, light & dark mode, Liquid Glass chrome.
- **Accessible.** VoiceOver labels for tools, tabs and controls; respects *Reduce Motion* and
  *Increase Contrast*; everything is reachable from the keyboard and the menu bar.
- **Fast.** Tabs that are off-screen are not loaded until you scroll to them, drawings are cached
  as paths, and the canvas autosaves in the background.
- **Private by default.** No accounts, no telemetry. The canvas is a JSON file in the app's sandbox;
  searches go to DuckDuckGo. Import/Export lets you move canvases around.

It does **not** reimplement a browser engine — it is a thin, native AppKit/SwiftUI shell around
WebKit, so pages behave exactly like they do in Safari.

## Keyboard shortcuts

Press **?** in the app for the full cheat sheet.

| Tabs | | Canvas | |
|---|---|---|---|
| New tab | ⌘T | Pan | scroll · space-drag · H |
| New child tab | ⌥⌘T | Zoom | pinch · ⌘-scroll · ⌘= / ⌘− |
| Open link as child | ⌘-click (⇧⌘-click to jump) | Fit all / selection | ⇧1 · ⇧2 |
| Address bar | ⌘L | Actual size | ⌘0 |
| Focus tab | ⌘↩ · double-click title | Tidy up tree | ⌥⌘L |
| Find tab | ⌘K | Grid / snap | G · ⇧⌘' |
| Back / Forward / Reload | ⌘[ · ⌘] · ⌘R | Minimap | ⇧⌘M |

| Drawing | | Editing | |
|---|---|---|---|
| Select / Hand | V · H | Undo / Redo | ⌘Z · ⇧⌘Z |
| Rectangle / Diamond / Ellipse | R · D · O | Copy / Paste / Duplicate | ⌘C · ⌘V · ⌘D |
| Arrow / Line / Draw | A · L · P | Delete | ⌫ |
| Text | T · double-click canvas | Nudge | arrows (⇧ for big steps) |
| Eraser | E | Above / behind tabs | ⌥⌘] · ⌥⌘[ |
| Keep tool active | Q | Square / straight angles | hold ⇧ |

Single-key shortcuts only apply while the canvas has focus, so typing into web pages is never hijacked.

## Building

Requirements: macOS 26 or later, Xcode 26 or later.

```bash
make run    # build (Debug) and launch
make test   # run the unit tests of the canvas core
```

Or open `InfinityBrowser.xcodeproj` in Xcode and press ⌘R. The project file is generated from
`project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`make project`).

## How it is built

```
CanvasCore/            Swift package, no UI: pure, unit-tested logic
  Camera.swift         world ↔ screen transforms, zoom around a point, fit & fly-to interpolation
  Document.swift       tabs (BrowserNode), annotations, the Codable canvas document
  Tree.swift           tree queries, collapse visibility, child placement, tidy tree layout
  Sketch.swift         seeded rough.js-style hand-drawn paths, hachure fills, arrowheads
  Arrange.swift        align / distribute, smart-guide snapping, annotation hit testing
  URLInput.swift       address bar parsing: URL, host, localhost or search
InfinityBrowser/
  Store/               @Observable CanvasStore: document, camera, selection, tools, undo, autosave
  Canvas/              AppKit: CanvasView (grid, edges, gestures, animation), NodeView (WKWebView tab),
                       OverlayView (drawings, labels, selection), inline text editing, menus, drag & drop
  UI/                  SwiftUI chrome: toolbar, style panel, zoom controls, minimap, tab switcher, help
```

Each tab is an `NSView` whose **bounds** are the tab's size in canvas units and whose **frame** is
its on-screen rectangle, so AppKit scales the live web view without WebKit ever re-laying out the
page while you zoom.

## Acknowledgements

- [Canvas browser](https://canvasbrowser.io) by [@joaodmj](https://x.com/joaodmj) — the idea and the inspiration.
- [Excalidraw](https://excalidraw.com) and [rough.js](https://roughjs.com) — the hand-drawn aesthetic and
  interaction model that the annotation tools follow (no code is shared; the sketch renderer is a
  small independent implementation).

## License

[MIT](LICENSE)
