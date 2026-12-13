import Foundation

/// A parsed shortcut such as `"cmd+shift+]"`, `"opt+left"` or `"q"`.
public struct KeyStroke: Equatable, Hashable, Sendable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let option = Modifiers(rawValue: 4)
        public static let control = Modifiers(rawValue: 8)
    }

    /// Special keys have a name; everything else is a single lowercase character.
    public enum Key: Hashable, Sendable {
        case character(Character)
        case named(String)
    }

    public static let namedKeys: Set<String> = [
        "return", "escape", "delete", "forwarddelete", "space", "tab",
        "left", "right", "up", "down", "home", "end", "pageup", "pagedown",
    ]

    public var key: Key
    public var modifiers: Modifiers

    public init(key: Key, modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Parses `"cmd+opt+t"`. Accepts cmd/command/⌘, shift/⇧, opt/option/alt/⌥, ctrl/control/⌃.
    /// Returns nil for an empty string (meaning "no shortcut") or anything unparseable.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return nil }
        // "+" itself as a key: "cmd++" or "+"
        var parts = trimmed.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if trimmed.hasSuffix("++") || trimmed == "+" {
            parts = Array(trimmed.dropLast().split(separator: "+").map(String.init)) + ["+"]
        }
        guard let last = parts.popLast(), !last.isEmpty else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            switch part {
            case "cmd", "command", "⌘": modifiers.insert(.command)
            case "shift", "⇧": modifiers.insert(.shift)
            case "opt", "option", "alt", "⌥": modifiers.insert(.option)
            case "ctrl", "control", "⌃": modifiers.insert(.control)
            default: return nil
            }
        }
        let aliases = ["enter": "return", "esc": "escape", "backspace": "delete", "del": "delete",
                       "arrowleft": "left", "arrowright": "right", "arrowup": "up", "arrowdown": "down"]
        let name = aliases[last] ?? last
        if Self.namedKeys.contains(name) {
            key = .named(name)
        } else if name.count == 1, let character = name.first {
            key = .character(character)
        } else {
            return nil
        }
        self.modifiers = modifiers
    }

    /// Parses a space-separated list such as `"r 2"` or `"delete forwarddelete"`.
    public static func list(_ text: String) -> [KeyStroke] {
        text.split(separator: " ").compactMap { KeyStroke(String($0)) }
    }

    public var description: String {
        var symbols = ""
        if modifiers.contains(.control) { symbols += "⌃" }
        if modifiers.contains(.option) { symbols += "⌥" }
        if modifiers.contains(.shift) { symbols += "⇧" }
        if modifiers.contains(.command) { symbols += "⌘" }
        switch key {
        case let .character(c): return symbols + String(c).uppercased()
        case let .named(name):
            let glyphs = ["return": "↩", "escape": "⎋", "delete": "⌫", "forwarddelete": "⌦", "space": "Space",
                          "tab": "⇥", "left": "←", "right": "→", "up": "↑", "down": "↓", "home": "↖",
                          "end": "↘", "pageup": "⇞", "pagedown": "⇟"]
            return symbols + (glyphs[name] ?? name)
        }
    }

    /// Matches a key event given its characters-ignoring-modifiers, a named key (if any) and modifiers.
    /// Shifted punctuation is matched leniently: "shift+/" matches an event whose characters are "?".
    public func matches(characters: String, namedKey: String?, modifiers eventModifiers: Modifiers) -> Bool {
        switch key {
        case let .named(name):
            return name == namedKey && modifiers == eventModifiers
        case let .character(c):
            guard namedKey == nil else { return false }
            let lower = characters.lowercased()
            if lower == String(c), modifiers == eventModifiers { return true }
            // Shifted symbols: the event reports "?" for shift+/, "!" for shift+1, …
            if modifiers.contains(.shift), eventModifiers == modifiers, let shifted = Self.shiftedSymbols[c],
               lower == String(shifted) { return true }
            return false
        }
    }

    static let shiftedSymbols: [Character: Character] = [
        "1": "!", "2": "@", "3": "#", "4": "$", "5": "%", "6": "^", "7": "&", "8": "*", "9": "(", "0": ")",
        "/": "?", ";": ":", "'": "\"", ",": "<", ".": ">", "[": "{", "]": "}", "-": "_", "=": "+", "`": "~", "\\": "|",
    ]
}

/// An sRGB color parsed from `#RGB`, `#RRGGBB` or `#RRGGBBAA`.
public struct RGBA: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("#") else { return nil }
        text.removeFirst()
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        let hasAlpha = text.count == 8
        let v = hasAlpha ? value : (value << 8 | 0xFF)
        red = Double((v >> 24) & 0xFF) / 255
        green = Double((v >> 16) & 0xFF) / 255
        blue = Double((v >> 8) & 0xFF) / 255
        alpha = Double(v & 0xFF) / 255
    }
}
