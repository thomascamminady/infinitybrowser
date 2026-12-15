import CanvasCore
import SwiftUI

/// Arrows at the window's edge pointing to the unread tabs of the tree you're on that are off
/// screen: a page you opened in the background is never lost out of view. Click one to go there
/// (which reads it, so its arrow goes). Arrows that would overlap become one, with a count.
struct UnreadArrows: View {
    @Bindable var store: CanvasStore
    /// Room kept clear for the toolbar above and the bars below.
    let insets: EdgeInsets

    var body: some View {
        // The space it is given, which is the canvas's: it must never ask for more.
        GeometryReader { geometry in
            arrows(in: geometry.size)
        }
    }

    private func arrows(in size: CGSize) -> some View {
        let tabs = store.offScreenUnread(in: CGRect(origin: .zero, size: size))
        let order = tabs.count > 1 ? store.document.readingOrder : []
        let markers = Self.markers(for: Self.sorted(tabs, by: order), camera: store.camera, size: size, insets: insets)
        return ZStack(alignment: .topLeading) {
            ForEach(markers) { marker in
                Button { store.jumpToTab(marker.target) } label: { arrow(marker) }
                    .buttonStyle(.plain)
                    .help(marker.titles.count == 1 ? "Unread: \(marker.titles[0])"
                        : "\(marker.titles.count) unread tabs: " + marker.titles.prefix(4).joined(separator: ", "))
                    .accessibilityLabel(marker.titles.count == 1 ? "Unread tab \(marker.titles[0]), off screen"
                        : "\(marker.titles.count) unread tabs off screen")
                    .position(marker.point)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: markers.map(\.id))
    }

    private func arrow(_ marker: Marker) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .bold))
                .rotationEffect(.radians(marker.angle))
            if marker.titles.count > 1 {
                Text("\(marker.titles.count)").font(.system(size: 11, weight: .bold).monospacedDigit())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, marker.titles.count > 1 ? 7 : 0)
        .frame(minWidth: 24, minHeight: 24)
        .background(Capsule().fill(Color.accentColor))
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        .contentShape(Capsule())
    }

    // MARK: Placement

    struct Marker: Identifiable, Equatable {
        /// The tab it goes to: the first of its tabs in reading order.
        let target: UUID
        var id: UUID { target }
        let point: CGPoint
        /// Toward the tab, in radians (0 points right, clockwise on screen).
        let angle: Double
        var titles: [String]
    }

    static func sorted(_ tabs: [BrowserNode], by order: [UUID]) -> [BrowserNode] {
        guard tabs.count > 1 else { return tabs }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return tabs.sorted { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
    }

    /// Where each tab's arrow goes: where the line from the middle of the free area to the tab
    /// leaves that area. Arrows closer than `mergeDistance` become one.
    static func markers(for tabs: [BrowserNode], camera: Camera, size: CGSize, insets: EdgeInsets,
                        mergeDistance: CGFloat = 32) -> [Marker] {
        let area = CGRect(x: insets.leading, y: insets.top, width: size.width - insets.leading - insets.trailing,
                          height: size.height - insets.top - insets.bottom)
        guard area.width > 0, area.height > 0 else { return [] }
        let center = CGPoint(x: area.midX, y: area.midY)
        var markers: [Marker] = []
        for tab in tabs {
            let target = camera.toScreen(tab.frame)
            let dx = target.midX - center.x, dy = target.midY - center.y
            guard dx != 0 || dy != 0 else { continue }
            var t = CGFloat.infinity
            if dx > 0 { t = min(t, (area.maxX - center.x) / dx) }
            if dx < 0 { t = min(t, (area.minX - center.x) / dx) }
            if dy > 0 { t = min(t, (area.maxY - center.y) / dy) }
            if dy < 0 { t = min(t, (area.minY - center.y) / dy) }
            let point = CGPoint(x: center.x + dx * t, y: center.y + dy * t)
            let title = tab.displayName
            if let near = markers.firstIndex(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < mergeDistance }) {
                markers[near].titles.append(title)
            } else {
                markers.append(Marker(target: tab.id, point: point, angle: atan2(dy, dx), titles: [title]))
            }
        }
        return markers
    }
}
