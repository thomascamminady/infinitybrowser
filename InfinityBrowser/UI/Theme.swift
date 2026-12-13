import AppKit
import CanvasCore
import SwiftUI

/// Colors and fonts shared by the canvas and the SwiftUI chrome, built from the config.
/// `apply(_:)` runs on the main thread whenever the config changes; drawing reads these values.
enum Theme {
    nonisolated(unsafe) private(set) static var config = AppConfig.default
    nonisolated(unsafe) private(set) static var canvasBackground = themed(AppConfig.default.appearance.canvasBackground)
    nonisolated(unsafe) private(set) static var gridDot = themed(AppConfig.default.grid.color, contrastBoost: 2.2)
    nonisolated(unsafe) private(set) static var edge = themed(AppConfig.default.edges.color, contrastBoost: 2.2)
    nonisolated(unsafe) private(set) static var ink = themed(AppConfig.default.drawing.ink)
    nonisolated(unsafe) private(set) static var accent: NSColor = .controlAccentColor
    nonisolated(unsafe) private(set) static var guide: NSColor = .systemPink
    nonisolated(unsafe) private(set) static var treePalette: [NSColor] = AppConfig.default.edges.treePalette.compactMap(NSColor.init(hex:))

    @MainActor
    static func apply(_ config: AppConfig) {
        self.config = config
        canvasBackground = themed(config.appearance.canvasBackground)
        gridDot = themed(config.grid.color, contrastBoost: 2.2)
        edge = themed(config.edges.color, contrastBoost: 2.2)
        ink = themed(config.drawing.ink)
        accent = config.appearance.accentColor == "system" ? .controlAccentColor : NSColor(hex: config.appearance.accentColor) ?? .controlAccentColor
        guide = NSColor(hex: config.snapping.guideColor) ?? .systemPink
        treePalette = config.edges.treePalette.compactMap(NSColor.init(hex:))
        if treePalette.isEmpty { treePalette = [.systemIndigo] }
        switch config.appearance.theme {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// A color that switches between light and dark mode, optionally stronger with Increase Contrast.
    private static func themed(_ color: ThemedColor, contrastBoost: CGFloat = 1) -> NSColor {
        let light = NSColor(hex: color.light) ?? .gray
        let dark = NSColor(hex: color.dark) ?? .gray
        return NSColor(name: nil) { appearance in
            let base = appearance.isDark ? dark : light
            guard contrastBoost != 1, NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast else { return base }
            return base.withAlphaComponent(min(1, base.alphaComponent * contrastBoost))
        }
    }

    static var strokePalette: [String] { config.drawing.strokePalette }
    /// Background palette (`nil` = transparent).
    static var fillPalette: [String?] { config.drawing.fillPalette.map { $0 == "none" ? nil : $0 } }

    static func color(_ token: String?) -> NSColor {
        guard let token else { return .clear }
        if token == "ink" { return ink }
        return NSColor(hex: token) ?? ink
    }

    /// The color of a tree, as a palette string, with the configured opacity applied.
    static func treeColor(_ hex: String?) -> NSColor {
        let base = hex.flatMap(NSColor.init(hex:)) ?? treePalette[0]
        return base.withAlphaComponent(config.edges.treeColorOpacity)
    }

    /// A group's or tab's own color at full strength; neutral gray without one.
    static func swatch(_ hex: String?) -> NSColor {
        hex.flatMap(NSColor.init(hex:)) ?? .secondaryLabelColor
    }

    private static let colorNames: [String: String] = [
        "#5B5BD6": "Indigo", "#12A594": "Teal", "#E5484D": "Red", "#F76B15": "Orange",
        "#8E4EC6": "Purple", "#0090FF": "Blue", "#E93D82": "Pink", "#46A758": "Green",
    ]

    /// A friendly name for a palette color, for menus and VoiceOver.
    static func colorName(_ hex: String) -> String { colorNames[hex.uppercased()] ?? hex }

    /// A round color swatch for menus.
    static func swatchImage(_ hex: String?) -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            if let hex, let color = NSColor(hex: hex) {
                color.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            } else {
                NSColor.secondaryLabelColor.setStroke()
                let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
                path.lineWidth = 1
                path.stroke()
            }
            return true
        }
        image.accessibilityDescription = hex.map(colorName) ?? "No color"
        return image
    }

    static func font(_ family: FontFamily, size: CGFloat) -> NSFont {
        switch family {
        case .hand:
            if config.drawing.handFont != "rounded", let font = NSFont(name: config.drawing.handFont, size: size) { return font }
            return rounded(size)
        case .normal: return .systemFont(ofSize: size, weight: .regular)
        case .code:
            return NSFont(name: config.drawing.codeFont, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

private func rounded(_ size: CGFloat) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: .medium)
    guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
    return NSFont(descriptor: descriptor, size: size) ?? base
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSColor {
    /// `#RGB`, `#RRGGBB` or `#RRGGBBAA` (the leading `#` is optional).
    convenience init?(hex: String) {
        let text = hex.hasPrefix("#") ? hex : "#" + hex
        guard let rgba = RGBA(hex: text) else { return nil }
        self.init(srgbRed: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
    }
}

extension Color {
    init(token: String?) {
        self.init(nsColor: Theme.color(token))
    }
}
