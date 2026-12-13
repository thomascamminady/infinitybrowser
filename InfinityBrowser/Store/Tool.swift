import CanvasCore

/// The active canvas tool, Excalidraw-style.
enum Tool: String, CaseIterable, Identifiable {
    case select, hand, rectangle, diamond, ellipse, arrow, line, pen, text, eraser

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: "Select"
        case .hand: "Hand (pan)"
        case .rectangle: "Rectangle"
        case .diamond: "Diamond"
        case .ellipse: "Ellipse"
        case .arrow: "Arrow"
        case .line: "Line"
        case .pen: "Draw"
        case .text: "Text"
        case .eraser: "Eraser"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .hand: "hand.raised"
        case .rectangle: "square"
        case .diamond: "diamond"
        case .ellipse: "circle"
        case .arrow: "arrow.right"
        case .line: "line.diagonal"
        case .pen: "pencil.and.scribble"
        case .text: "textformat"
        case .eraser: "eraser"
        }
    }

    /// Single-key shortcut, plus the number key Excalidraw uses.
    var key: Character {
        switch self {
        case .select: "v"
        case .hand: "h"
        case .rectangle: "r"
        case .diamond: "d"
        case .ellipse: "o"
        case .arrow: "a"
        case .line: "l"
        case .pen: "p"
        case .text: "t"
        case .eraser: "e"
        }
    }

    var numberKey: Character? {
        switch self {
        case .select: "1"
        case .rectangle: "2"
        case .diamond: "3"
        case .ellipse: "4"
        case .arrow: "5"
        case .line: "6"
        case .pen: "7"
        case .text: "8"
        case .eraser: "0"
        case .hand: nil
        }
    }

    /// Tools that create annotations; they capture the mouse even over web pages.
    var isDrawing: Bool {
        switch self {
        case .select, .hand: false
        default: true
        }
    }

    var annotationKind: AnnotationKind? {
        switch self {
        case .rectangle: .rectangle
        case .diamond: .diamond
        case .ellipse: .ellipse
        case .arrow: .arrow
        case .line: .line
        case .pen: .freehand
        case .text: .text
        default: nil
        }
    }

    static func forKey(_ character: Character) -> Tool? {
        allCases.first { $0.key == character || $0.numberKey == character }
    }
}
