import SwiftUI

/// The "?" cheat sheet.
struct ShortcutsHelp: View {
    @Binding var isPresented: Bool

    private let sections: [(String, [(String, String)])] = [
        ("Tabs", [
            ("New tab", "⌘T"),
            ("New child tab", "⌥⌘T"),
            ("Open link as child tab", "⌘-click"),
            ("…and jump to it", "⇧⌘-click"),
            ("Address bar", "⌘L"),
            ("Focus tab", "⌘↩ · double-click title"),
            ("Fill window with tab", "⌥⌘F"),
            ("Back / Forward / Reload", "⌘[ · ⌘] · ⌘R"),
            ("Next / previous tab", "⇧⌘] · ⇧⌘["),
            ("Find a tab", "⌘K"),
            ("Collapse children", "⌥⌘."),
            ("Close tab", "⌘W · ⌫"),
        ]),
        ("Canvas", [
            ("Pan", "Scroll · Space-drag · H"),
            ("Zoom", "Pinch · ⌘-scroll · ⌘= / ⌘−"),
            ("Zoom to fit / selection", "⇧1 · ⇧2"),
            ("Actual size", "⌘0"),
            ("Tidy up tree", "⌥⌘L"),
            ("Snap to grid", "⇧⌘'"),
            ("Show grid", "G · ⌘'"),
            ("Minimap", "⇧⌘M"),
        ]),
        ("Drawing", [
            ("Select", "V · 1"),
            ("Rectangle / Diamond / Ellipse", "R · D · O"),
            ("Arrow / Line", "A · L"),
            ("Draw (ink)", "P"),
            ("Text", "T · double-click"),
            ("Eraser", "E"),
            ("Keep tool active", "Q"),
            ("Square / straight angles", "hold ⇧"),
            ("From center · no snapping", "hold ⌥"),
        ]),
        ("Editing", [
            ("Undo / Redo", "⌘Z · ⇧⌘Z"),
            ("Copy / Paste / Duplicate", "⌘C · ⌘V · ⌘D"),
            ("Select all", "⌘A"),
            ("Nudge", "Arrows · ⇧Arrows"),
            ("Edit text or label", "↩ · double-click"),
            ("Behind / above tabs", "⌥⌘[ · ⌥⌘]"),
            ("Paste a link", "creates a tab"),
        ]),
    ]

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
                Text("Inspired by Canvas browser · canvasbrowser.io")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(28)
            .frame(width: 720)
            .glassEffect(.regular, in: .rect(cornerRadius: 20))
        }
    }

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
