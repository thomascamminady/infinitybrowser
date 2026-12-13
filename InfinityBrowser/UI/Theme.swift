import AppKit
import CanvasCore
import SwiftUI

/// Colors and fonts shared by the canvas and the SwiftUI chrome.
enum Theme {
    static let canvasBackground = NSColor(name: "canvasBackground") { appearance in
        appearance.isDark ? NSColor(srgbRed: 0.075, green: 0.078, blue: 0.09, alpha: 1)
            : NSColor(srgbRed: 0.976, green: 0.976, blue: 0.98, alpha: 1)
    }

    private static var highContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    static let gridDot = NSColor(name: "gridDot") { appearance in
        let alpha: CGFloat = highContrast ? 0.3 : (appearance.isDark ? 0.10 : 0.13)
        return appearance.isDark ? NSColor(white: 1, alpha: alpha) : NSColor(white: 0, alpha: alpha)
    }

    static let edge = NSColor(name: "edge") { appearance in
        let alpha: CGFloat = highContrast ? 0.75 : (appearance.isDark ? 0.34 : 0.3)
        return appearance.isDark ? NSColor(white: 1, alpha: alpha) : NSColor(white: 0, alpha: alpha)
    }

    static let ink = NSColor(name: "ink") { appearance in
        appearance.isDark ? NSColor(srgbRed: 0.88, green: 0.88, blue: 0.9, alpha: 1)
            : NSColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
    }

    static let selection = NSColor.controlAccentColor

    /// Stroke palette, modelled on Excalidraw's defaults.
    static let strokePalette: [String] = ["ink", "#e03131", "#2f9e44", "#1971c2", "#f08c00", "#9c36b5"]
    /// Background palette (`nil` = transparent).
    static let fillPalette: [String?] = [nil, "#ffc9c9", "#b2f2bb", "#a5d8ff", "#ffec99", "#eebefa"]

    static func color(_ token: String?) -> NSColor {
        guard let token else { return .clear }
        if token == "ink" { return ink }
        return NSColor(hex: token) ?? ink
    }

    static func font(_ family: FontFamily, size: CGFloat) -> NSFont {
        switch family {
        case .hand:
            return NSFont(name: "ChalkboardSE-Regular", size: size)
                ?? NSFont(name: "Noteworthy-Light", size: size)
                ?? .systemFont(ofSize: size)
        case .normal: return .systemFont(ofSize: size, weight: .regular)
        case .code: return .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSColor {
    convenience init?(hex: String) {
        var string = hex.trimmingCharacters(in: .whitespaces)
        if string.hasPrefix("#") { string.removeFirst() }
        guard string.count == 6, let value = UInt32(string, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

extension Color {
    init(token: String?) {
        self.init(nsColor: Theme.color(token))
    }
}
