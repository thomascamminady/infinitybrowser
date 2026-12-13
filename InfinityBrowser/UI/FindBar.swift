import CanvasCore
import SwiftUI

/// Find in page: a small floating bar. Return finds the next match, ⇧Return the previous one,
/// Escape closes it.
struct FindBar: View {
    @Bindable var store: CanvasStore
    @FocusState private var focused: Bool

    private var query: Binding<String> {
        Binding(get: { store.findBar?.query ?? "" }, set: { store.findBar?.query = $0 })
    }

    var body: some View {
        if let bar = store.findBar {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Find in page", text: query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .frame(width: 190)
                    .focused($focused)
                    .onSubmit { store.find(backwards: NSEvent.modifierFlags.contains(.shift)) }
                    .onKeyPress(.escape) { store.closeFindBar(); return .handled }
                    .accessibilityLabel("Find in page")
                Text(status(bar))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(bar.notFound ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
                if store.focusModeTabID == nil, let title = store.node(bar.tabID)?.displayTitle {
                    Text("in \(title)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                }
                Divider().frame(height: 16)
                Button { store.find(backwards: true) } label: { Image(systemName: "chevron.up") }
                    .help("Previous match (⇧Return)")
                    .accessibilityLabel("Previous match")
                Button { store.find() } label: { Image(systemName: "chevron.down") }
                    .help("Next match (Return)")
                    .accessibilityLabel("Next match")
                Button("Done") { store.closeFindBar() }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassEffect(.regular, in: .capsule)
            .onAppear { focused = true }
            .onChange(of: bar.focusRequest) { focused = true }
            .onChange(of: bar.query) { store.find(restart: true) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Find in page")
        }
    }

    private func status(_ bar: FindBarState) -> String {
        guard !bar.query.isEmpty else { return "" }
        if bar.notFound { return "Not found" }
        guard let count = bar.count else { return "" }
        if bar.current > 0 { return "\(min(bar.current, count)) of \(count)" }
        return count == 1 ? "1 match" : "\(count) matches"
    }
}
