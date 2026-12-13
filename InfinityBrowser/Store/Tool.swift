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
}
