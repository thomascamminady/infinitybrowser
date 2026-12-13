import AppKit
import CanvasCore
import SwiftUI

/// Shortcuts from the config's `keyboard` section, parsed once per config change.
struct KeyBindings: Equatable {
    var tools: [(stroke: KeyStroke, tool: Tool)] = []
    var canvas: [(stroke: KeyStroke, action: String)] = []
    var menu: [String: KeyStroke] = [:]

    init(_ keyboard: AppConfig.Keyboard) {
        for tool in Tool.allCases {
            for stroke in KeyStroke.list(keyboard.tools[tool.rawValue] ?? "") { tools.append((stroke, tool)) }
        }
        for (action, keys) in keyboard.canvas.sorted(by: { $0.key < $1.key }) {
            for stroke in KeyStroke.list(keys) { canvas.append((stroke, action)) }
        }
        for (name, keys) in keyboard.menu {
            if let stroke = KeyStroke.list(keys).first { menu[name] = stroke }
        }
    }

    static func == (a: KeyBindings, b: KeyBindings) -> Bool {
        a.tools.map(\.stroke) == b.tools.map(\.stroke) && a.tools.map(\.tool) == b.tools.map(\.tool)
            && a.canvas.map(\.stroke) == b.canvas.map(\.stroke) && a.canvas.map(\.action) == b.canvas.map(\.action)
            && a.menu == b.menu
    }

    func tool(for event: KeyEvent) -> Tool? {
        tools.first { event.matches($0.stroke) }?.tool
    }

    func canvasAction(for event: KeyEvent) -> String? {
        canvas.first { event.matches($0.stroke) }?.action
    }

    /// The first key for a tool, for tooltips and the shortcut sheet.
    func key(for tool: Tool) -> KeyStroke? { tools.first { $0.tool == tool }?.stroke }

    func keys(forCanvasAction action: String) -> [KeyStroke] { canvas.filter { $0.action == action }.map(\.stroke) }

    /// A SwiftUI shortcut for a menu command, or nil when it is unbound.
    func shortcut(_ name: String) -> KeyboardShortcut? {
        menu[name].flatMap(\.keyboardShortcut)
    }
}

/// The parts of a key event that shortcuts match against.
struct KeyEvent {
    var characters: String
    var namedKey: String?
    var modifiers: KeyStroke.Modifiers

    static let namedKeyCodes: [UInt16: String] = [
        36: "return", 76: "return", 53: "escape", 51: "delete", 117: "forwarddelete", 49: "space", 48: "tab",
        123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
    ]

    init(characters: String, namedKey: String?, modifiers: KeyStroke.Modifiers) {
        self.characters = characters
        self.namedKey = namedKey
        self.modifiers = modifiers
    }

    init(_ event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: KeyStroke.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        self.modifiers = modifiers
        namedKey = Self.namedKeyCodes[event.keyCode]
        // Ignores every modifier except shift: option+t gives "t", shift+/ gives "?".
        characters = event.charactersIgnoringModifiers ?? ""
    }

    func matches(_ stroke: KeyStroke) -> Bool {
        stroke.matches(characters: characters, namedKey: namedKey, modifiers: modifiers)
    }
}

extension KeyStroke {
    var keyboardShortcut: KeyboardShortcut? {
        let equivalent: KeyEquivalent
        switch key {
        case let .character(c):
            equivalent = KeyEquivalent(c)
        case let .named(name):
            switch name {
            case "return": equivalent = .return
            case "escape": equivalent = .escape
            case "delete": equivalent = .delete
            case "forwarddelete": equivalent = .deleteForward
            case "space": equivalent = .space
            case "tab": equivalent = .tab
            case "left": equivalent = .leftArrow
            case "right": equivalent = .rightArrow
            case "up": equivalent = .upArrow
            case "down": equivalent = .downArrow
            case "home": equivalent = .home
            case "end": equivalent = .end
            case "pageup": equivalent = .pageUp
            case "pagedown": equivalent = .pageDown
            default: return nil
            }
        }
        var flags: SwiftUI.EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: flags)
    }
}
