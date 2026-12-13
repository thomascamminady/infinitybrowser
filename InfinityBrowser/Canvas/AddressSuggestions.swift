import AppKit
import CanvasCore
import SwiftUI

/// The list under an address field while typing: open tabs and history. It lives in its own
/// small window so it keeps its size however far the canvas is zoomed out, and it never takes
/// keyboard focus from the field.
@MainActor
final class AddressSuggestions {
    static let shared = AddressSuggestions()

    @Observable
    @MainActor
    final class Model {
        var items: [AddressSuggestion] = []
        var highlighted: Int?
        var choose: (AddressSuggestion) -> Void = { _ in }
    }

    let model = Model()
    private weak var field: NSTextField?
    private lazy var panel: NSPanel = {
        let panel = SuggestionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.contentView = FirstClickHostingView(rootView: SuggestionList(model: model))
        return panel
    }()

    static let rowHeight: CGFloat = 44

    var isVisible: Bool { panel.isVisible && !model.items.isEmpty }
    var highlightedItem: AddressSuggestion? { model.highlighted.flatMap { model.items.indices.contains($0) ? model.items[$0] : nil } }

    func show(_ items: [AddressSuggestion], below field: NSTextField, choose: @escaping (AddressSuggestion) -> Void) {
        guard !items.isEmpty, let window = field.window else { hide(); return }
        let previous = highlightedItem
        model.items = items
        model.highlighted = previous.flatMap { items.firstIndex(of: $0) }
        model.choose = choose
        self.field = field
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        reposition()
        panel.orderFront(nil)
    }

    func hide() {
        model.items = []
        model.highlighted = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        field = nil
    }

    /// Follows the field when the canvas moves; hides if the field is no longer on screen.
    func reposition() {
        guard let field, let window = field.window, panel.isVisible || !model.items.isEmpty else { return }
        let inWindow = field.convert(field.bounds, to: nil)
        guard window.contentView?.bounds.intersects(inWindow) == true else { hide(); return }
        let onScreen = window.convertToScreen(inWindow)
        let width = min(max(onScreen.width, 460), 720)
        let height = CGFloat(model.items.count) * Self.rowHeight + 12
        panel.setFrame(CGRect(x: onScreen.minX, y: onScreen.minY - height - 4, width: width, height: height), display: true)
    }

    /// Moves the highlight; returns false when there is nothing to move through.
    @discardableResult
    func moveHighlight(by step: Int) -> Bool {
        guard isVisible else { return false }
        let count = model.items.count
        if let current = model.highlighted {
            let next = current + step
            model.highlighted = next < 0 ? nil : min(next, count - 1)
        } else if step > 0 {
            model.highlighted = 0
        }
        return true
    }

    func isShowing(for field: NSTextField) -> Bool { isVisible && self.field === field }
}

/// The panel is never key, so its rows must take the very first click.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A panel that never becomes key, so typing stays in the address field.
private final class SuggestionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct SuggestionList: View {
    let model: AddressSuggestions.Model

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                Button { model.choose(item) } label: { row(item, highlighted: model.highlighted == index) }
                    .buttonStyle(.plain)
                    .onHover { if $0 { model.highlighted = index } }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Its own window has nothing behind it for glass to show, so a blurred material instead.
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }

    private func row(_ item: AddressSuggestion, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isTab(item) ? "square.on.square" : "clock.arrow.circlepath")
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? AddressText.display(item.url) : item.title)
                    .font(.system(size: 13))
                    .lineLimit(1)
                Text(AddressText.display(item.url))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isTab(item) {
                Text("Switch to Tab")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.quaternary))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: AddressSuggestions.rowHeight)
        .background(RoundedRectangle(cornerRadius: 8).fill(highlighted ? Color.accentColor.opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isTab(item) ? "Switch to tab: \(item.title)" : "\(item.title), \(AddressText.display(item.url))")
    }

    private func isTab(_ item: AddressSuggestion) -> Bool {
        if case .openTab = item.kind { return true }
        return false
    }
}
