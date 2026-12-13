import CanvasCore
import SwiftUI

/// Excalidraw-style properties panel for the drawing tools and selected annotations.
struct StylePanel: View {
    @Bindable var store: CanvasStore

    /// Shows the style of the first selected annotation, else the current tool style.
    private var style: AnnotationStyle { store.selectedAnnotations.first?.style ?? store.style }
    private var kinds: Set<AnnotationKind> {
        let selected = Set(store.selectedAnnotations.map(\.kind))
        if !selected.isEmpty { return selected }
        return store.tool.annotationKind.map { [$0] } ?? []
    }

    private var showsFill: Bool { kinds.contains { $0.isShape } }
    private var showsText: Bool { kinds.contains(.text) || kinds.contains { $0.isShape } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Stroke") {
                HStack(spacing: 5) {
                    ForEach(Theme.strokePalette, id: \.self) { token in
                        Swatch(token: token, selected: style.strokeColor == token) {
                            store.updateStyle { $0.strokeColor = token }
                        }
                    }
                }
            }

            if showsFill {
                section("Background") {
                    HStack(spacing: 5) {
                        ForEach(Theme.fillPalette, id: \.self) { token in
                            Swatch(token: token, selected: style.fillColor == token) {
                                store.updateStyle { $0.fillColor = token }
                            }
                        }
                    }
                }
                if style.fillColor != nil {
                    section("Fill") {
                        Segmented(selection: style.fillStyle, options: [
                            (.hachure, "line.3.horizontal.decrease", "Hachure"),
                            (.crossHatch, "number", "Cross-hatch"),
                            (.solid, "square.fill", "Solid"),
                        ]) { value in store.updateStyle { $0.fillStyle = value } }
                    }
                }
            }

            if kinds != [.text] {
                section("Stroke width") {
                    Segmented(selection: style.strokeWidth, options: [
                        (CGFloat(1), "minus", "Thin"),
                        (CGFloat(2), "line.3.horizontal", "Bold"),
                        (CGFloat(4), "equal", "Extra bold"),
                    ]) { value in store.updateStyle { $0.strokeWidth = value } }
                }
                section("Stroke style") {
                    Segmented(selection: style.dash, options: [
                        (.solid, "line.diagonal", "Solid"),
                        (.dashed, "square.dashed", "Dashed"),
                        (.dotted, "circle.dotted", "Dotted"),
                    ]) { value in store.updateStyle { $0.dash = value } }
                }
                section("Sloppiness") {
                    Segmented(selection: style.sloppiness, options: [
                        (0, "line.diagonal", "Architect"),
                        (1, "scribble", "Artist"),
                        (2, "scribble.variable", "Cartoonist"),
                    ]) { value in store.updateStyle { $0.sloppiness = value } }
                }
            }

            if showsText {
                section("Font") {
                    Segmented(selection: style.fontFamily, options: [
                        (.hand, "pencil.and.outline", "Hand-drawn"),
                        (.normal, "textformat", "Normal"),
                        (.code, "chevron.left.forwardslash.chevron.right", "Code"),
                    ]) { value in store.updateStyle { $0.fontFamily = value } }
                }
                section("Font size") {
                    Segmented(selection: style.fontSize, options: [
                        (CGFloat(18), "textformat.size.smaller", "Small"),
                        (CGFloat(28), "textformat.size", "Medium"),
                        (CGFloat(40), "textformat.size.larger", "Large"),
                        (CGFloat(64), "character", "Extra large"),
                    ]) { value in store.updateStyle { $0.fontSize = value } }
                }
            }

            section("Opacity") {
                Slider(value: Binding(get: { style.opacity }, set: { value in store.updateStyle { $0.opacity = value } }),
                       in: 0.1 ... 1)
                    .controlSize(.small)
            }

            if !store.selectedAnnotations.isEmpty {
                section("Layer & actions") {
                    HStack(spacing: 2) {
                        ToolbarButton(symbol: "square.3.layers.3d.top.filled", help: "Bring to front (above tabs)") { store.setLayer(.front) }
                        ToolbarButton(symbol: "square.3.layers.3d.bottom.filled", help: "Send behind tabs") { store.setLayer(.back) }
                        ToolbarButton(symbol: "plus.square.on.square", help: "Duplicate (⌘D)") { store.duplicateSelection() }
                        ToolbarButton(symbol: "trash", help: "Delete (⌫)") { store.deleteSelection() }
                    }
                }
            }
        }
        .padding(6)
        .frame(width: 208, alignment: .leading)
        .floatingPanel()
    }

    @ViewBuilder
    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            content()
        }
    }
}

private struct Swatch: View {
    let token: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(token == nil ? Color.clear : Color(token: token))
                if token == nil {
                    Image(systemName: "slash.circle").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 26, height: 26)
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct Segmented<Value: Equatable>: View {
    let selection: Value
    let options: [(Value, String, String)]
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                let (value, symbol, help) = options[i]
                Button { onSelect(value) } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 34, height: 26)
                        .background {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(value == selection ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(value == selection ? Color.accentColor : .clear, lineWidth: 1.5)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(help)
            }
        }
    }
}
