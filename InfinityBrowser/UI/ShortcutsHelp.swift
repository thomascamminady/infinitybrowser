import SwiftUI

/// The "?" cheat sheet, built from the shortcuts in the config file.
struct ShortcutsHelp: View {
    let store: CanvasStore
    @Binding var isPresented: Bool

    private func menu(_ name: String) -> String { store.keyBindings.menu[name]?.description ?? "—" }
    private func canvas(_ name: String) -> String {
        let keys = store.keyBindings.keys(forCanvasAction: name)
        return keys.isEmpty ? "—" : keys.map(\.description).joined(separator: " · ")
    }
    private func tool(_ tool: Tool) -> String {
        store.keyBindings.tools.filter { $0.tool == tool }.map(\.stroke.description).joined(separator: " · ")
    }

    private var sections: [(String, [(String, String)])] {
        [
            ("Tabs", [
                ("New canvas · private canvas", "\(menu("newCanvas")) · \(menu("newPrivateCanvas"))"),
                ("Next · previous canvas", "\(menu("nextCanvas")) · \(menu("previousCanvas"))"),
                ("Next · previous tree", "\(menu("goToNextTree")) · \(menu("goToPreviousTree"))"),
                ("Next unread tab (opened in the background, not read yet)", menu("goToNextUnread")),
                ("Keep a tab for later: mark it unread", menu("markAsUnread")),
                ("Canvas 1 … 8 · last canvas", "⌘1 … ⌘8 · ⌘9"),
                ("Move tabs to another canvas", "drag onto its canvas tab"),
                ("Rename a canvas", "double-click its canvas tab"),
                ("New tab · child tab · private tab", "\(menu("newTab")) · \(menu("newChildTab")) · \(menu("newPrivateTab"))"),
                ("Open link as child tab (again: back to that tab)", "⌘-click"),
                ("…the other way round", "⇧⌘-click"),
                ("Connect / spawn", "drag the ⊕ beside a tab"),
                ("Address bar", menu("openLocation")),
                ("…pick a suggestion · drop the completion", "↑ ↓ Return · Escape"),
                ("Focus mode (fill the window)", "\(canvas("toggleFocusMode")) · \(menu("toggleFocusMode")) · double-click a tab"),
                ("Zoom to tab", menu("focusTab")),
                ("Go to parent · child", "\(menu("goToParent")) · \(menu("goToChild"))"),
                ("Go to previous · next sibling", "\(menu("goToPreviousSibling")) · \(menu("goToNextSibling"))"),
                ("Walk the tree on the canvas", "\(canvas("navigateLeft")) \(canvas("navigateRight")) \(canvas("navigateUp")) \(canvas("navigateDown"))"),
                ("Back · Forward · Reload page", "\(menu("back")) · \(menu("forward")) · \(menu("reload"))"),
                ("…at a tab's first page: back to the tab you came from", "\(menu("back")) · mouse back button"),
                ("Back to the tab you were just on", "\(menu("findTab")) Return"),
                ("Search tabs (titles, addresses, page text)", menu("findTab")),
                ("Find in page · next · previous", "\(menu("findInPage")) · \(menu("findNext")) · \(menu("findPrevious"))"),
                ("Collapse children", menu("toggleChildren")),
                ("Close tab · reopen last closed", "\(menu("closeTab")) · \(menu("reopenClosedTab"))"),
                ("Close window (kept in History)", menu("closeWindow")),
                ("AutoFill password · all passwords", "\(menu("autoFillPassword")) · \(menu("showPasswords"))"),
            ]),
            ("Canvas", [
                ("Pan", "Scroll · Space-drag · \(tool(.hand))"),
                ("Scroll a page (instead of panning)", "click it first"),
                ("Zoom", "Pinch · ⌘-scroll · \(menu("zoomIn")) / \(menu("zoomOut"))"),
                ("Zoom to fit · selection", "\(canvas("zoomToFit")) · \(canvas("zoomToSelection"))"),
                ("Actual size", menu("actualSize")),
                ("Tidy up", menu("tidyUp")),
                ("Snap to grid", menu("toggleSnapToGrid")),
                ("Show grid", "\(canvas("toggleGrid")) · \(menu("toggleGrid"))"),
                ("Show · hide the minimap", "\(canvas("toggleMinimap")) · \(menu("toggleMinimap"))"),
                ("Minimize · expand the toolbar", menu("toggleToolbar")),
                ("Zoom the window", "double-click the top strip"),
                ("Settings file", menu("openSettings")),
            ]),
            ("Drawing", [
                ("Select", tool(.select)),
                ("Rectangle · Diamond · Ellipse", "\(tool(.rectangle)) · \(tool(.diamond)) · \(tool(.ellipse))"),
                ("Arrow · Line", "\(tool(.arrow)) · \(tool(.line))"),
                ("Draw (ink)", tool(.pen)),
                ("Text", "\(tool(.text)) · double-click"),
                ("Eraser", tool(.eraser)),
                ("Keep tool active", canvas("toggleToolLock")),
                ("Square / straight angles", "hold ⇧"),
                ("From center · no snapping", "hold ⌥"),
            ]),
            ("Editing", [
                ("Undo · Redo", "⌘Z · ⇧⌘Z"),
                ("Copy · Paste · Duplicate", "⌘C · ⌘V · \(menu("duplicate"))"),
                ("Select all", "⌘A"),
                ("Nudge", "Arrows · ⇧Arrows"),
                ("Edit text or address", canvas("editSelection")),
                ("Behind · above tabs", "\(menu("sendBehindTabs")) · \(menu("bringToFront"))"),
                ("Paste a link", "creates a tab"),
            ]),
        ]
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.15)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Keyboard shortcuts").font(.title2.weight(.semibold))
                    Spacer()
                    Button { isPresented = false } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Close")
                }
                let sections = sections
                Grid(alignment: .topLeading, horizontalSpacing: 36, verticalSpacing: 18) {
                    GridRow {
                        section(sections[0])
                        section(sections[1])
                    }
                    GridRow {
                        section(sections[2])
                        section(sections[3])
                    }
                }
                Text("Every shortcut can be changed in the settings file (\(menu("openSettings"))). Inspired by Canvas browser · canvasbrowser.io")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(28)
            .frame(width: 720)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
    }

    @ViewBuilder
    private func section(_ section: (String, [(String, String)])) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.0).font(.headline)
            ForEach(section.1, id: \.0) { item in
                HStack {
                    Text(item.0).foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Text(item.1).font(.system(.callout, design: .rounded).weight(.medium))
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(width: 310, alignment: .leading)
    }
}
