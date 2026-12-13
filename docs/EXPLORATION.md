# Exploration: similar tools and design options

## Similar projects

Infinity Browser exists because of **[Canvas browser](https://canvasbrowser.io)**, which puts tabs
on an infinite canvas as a tree. Other projects explore the same space, as browser extensions,
companion apps or whole workspaces:

| Project | What it is |
|---|---|
| [Canvas browser](https://canvasbrowser.io) | The inspiration: a browser whose tabs live on a canvas and connect as a tree. |
| [Vortex](https://github.com/Koushith/vortex) | Open-source (MIT) Chrome extension that turns the browser into a spatial canvas; links open as connected child nodes, and open tabs can be imported. |
| [Kortex](https://www.producthunt.com/p/kortex-spatial-tab-manager-workspace) | Spatial tab workspace extension: drag tabs into clusters and draw connections between them. |
| [TabNeuron](https://tetramatrix.github.io/TabNeuron/) | Desktop app plus a Chromium connector extension that maps the browsing session onto an infinite canvas. |
| [Spawn](https://github.com/dowdavid/spawn) | A developer canvas (PixiJS) with terminals, editors and browser previews side by side. |
| [TabTree](https://github.com/the-sumeet/TabTree) | Shows tabs as a tree graph of which tab opened which. |
| [WebGraph](https://addons.mozilla.org/en-US/firefox/addon/webgraph/) | Firefox add-on that draws your browsing as an interactive node graph. |
| [Tree Style Tab](https://addons.mozilla.org/firefox/addon/tree-style-tab/) | The long-standing Firefox sidebar that nests tabs under the tab they were opened from. |
| [Vivaldi forum](https://forum.vivaldi.net/post/644260) | Users asking for an infinite-canvas tab view in a mainstream browser. |

Most of these are extensions on top of Chrome or Firefox. Infinity Browser takes a different route:
a native macOS app around WebKit. The live pages sit on the canvas itself, so they can be read,
scrolled and used at any zoom level, and there is no screenshot or iframe layer.

## Design options considered

Most of these are settings in `~/.config/infinitybrowser/config.json`, so the alternatives stay available.

**Where new tabs go** (`spawn`). Next to their siblings (default) or near the parent. The tree can
be re-laid out each time a child opens (`autoLayout`: `off`, `tree`, `all`). The camera can stay
put, reveal the new tab, or fly to it, chosen separately for ⌘-click and for `target=_blank`.
Spawning animates the tab growing out of its parent. Dragging the ⊕ handle opens a tab exactly
where it is dropped, or connects two existing tabs.

**Layouts** (`layout`). Tidy tree, mind map (children split to both sides) or radial, in four
directions, with configurable gaps and parent alignment.

**Edges** (`edges`). Curved, elbow or straight; colored per tree or uniform; endpoint dots,
arrowheads, and a highlighted path from the selection to its root. The minimap draws the same routes.

**Reading a page** (`focusMode`). Zooming the camera to a tab (⌘↩) keeps the canvas around it, but
the page stays scaled and canvas gestures stay nearby. Focus mode lays the page out at 100% in the
whole window instead, like an ordinary browser tab. The open question was what happens when a page
opens a new tab:

- `peek` (default): show the canvas briefly so the new branch is visible, then focus the new tab;
- `follow`: switch straight to the new tab;
- `stay`: keep reading, and highlight the new tab in the tree bar;
- `canvas`: go back to the canvas.

⌘-clicked tabs open in the background and use `backgroundTabs`, which defaults to `stay`.

**Memory** (`tabs`). Lazy loading (nearest first, a few per frame), snapshots below a zoom level,
and hibernation of the least recently seen tabs beyond `maxLiveTabs`. A hibernated tab keeps its
back/forward history and scroll position. Media, camera, microphone and tabs being edited are
never hibernated.

**Not losing anything** (`persistence`). Atomic writes, rolling and daily backups, automatic
recovery from a damaged file, per-tab session state, and ⇧⌘T for closed subtrees, including the
group they were in.

**Address bar** (`browser`). Completion is inline, like Safari: it only ever appends to what was
typed, and the added part is selected, so typing on replaces it and Escape removes it. Without a
"/" it completes to a host, preferring the one with the most visits summed over its pages
("wik" → wikipedia.org rather than one article); with a "/" it completes to a whole address.
Pages are ranked by visits weighted by recency (frecency); open tabs count extra and are offered
as **Switch to Tab** rather than loaded twice. The list is a separate non-activating panel, so
typing never leaves the field. Open tabs and history are prepared once per edit, in the
background, so a keystroke only scans bytes (about 1 ms for an address prefix and 9 ms for
title words over 5000 pages). History is a plain JSON file that can be turned off; there is no
history window yet.

**Drawing interop.** Excalidraw's clipboard and file formats were chosen over SVG or images
because they round-trip. Shapes, text, arrows and frames come back editable, and tabs survive as
linked cards with their tree.

## Ideas not built yet

- Sync a canvas between Macs (iCloud Drive or a folder of your choice).
- Several canvases (workspaces), each with its own window.
- Per-group focus mode: read the tabs of a group one after another.
- A history window: browse and search past visits by day, and reopen them as a tree.

- Share a subtree as a read-only web page.
