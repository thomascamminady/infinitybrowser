import AppKit
import CanvasCore

/// A borderless text view placed over a text annotation (or a shape's label) while it is edited.
@MainActor
final class InlineTextEditor: NSTextView {
    var onFinish: (() -> Void)?
    private var finished = false

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish(); return } // Escape commits, like Excalidraw.
        if event.keyCode == 36, event.modifierFlags.contains(.command) { finish(); return }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { DispatchQueue.main.async { [weak self] in self?.finish() } }
        return result
    }

    func finish() {
        guard !finished else { return }
        finished = true
        onFinish?()
    }
}

extension CanvasView {
    /// Creates an empty text annotation at `world` and starts editing it.
    func beginTextAnnotation(at world: CGPoint) {
        let baseline = store.document
        var annotation = Annotation(kind: .text, rect: CGRect(origin: world, size: .zero), style: store.style,
                                    scale: store.newAnnotationScale)
        annotation.rect.size = TextMetrics.size(of: annotation)
        annotation.rect.origin.y -= annotation.rect.height / 2
        store.document.annotations.append(annotation)
        store.selection = [annotation.id]
        beginEditing(annotationID: annotation.id, baseline: baseline)
    }

    func beginEditing(annotationID: UUID, baseline: CanvasDocument? = nil) {
        guard let annotation = store.annotation(annotationID) else { return }
        if textEditor != nil { endTextEditing() }
        textEditBaseline = baseline ?? store.document
        editingAnnotationID = annotationID

        let editor = InlineTextEditor(frame: .zero)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.textContainer?.lineFragmentPadding = 0
        editor.string = annotation.text
        editor.delegate = self
        editor.onFinish = { [weak self] in self?.endTextEditing() }
        textEditor = editor
        addSubview(editor)
        styleTextEditor()
        positionTextEditor()
        window?.makeFirstResponder(editor)
        editor.selectAll(nil)
        setNeedsRedraw()
    }

    private func styleTextEditor() {
        guard let editor = textEditor, let id = editingAnnotationID, let annotation = store.annotation(id) else { return }
        var style = annotation.renderStyle
        style.fontSize *= store.camera.zoom
        let attributes = TextMetrics.attributes(style, centered: annotation.kind.isShape)
        editor.typingAttributes = attributes
        editor.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertionPointColor = Theme.color(annotation.style.strokeColor)
        editor.alignment = annotation.kind.isShape ? .center : .left
    }

    /// Keeps the editor glued to its annotation while the camera moves or the text grows.
    func positionTextEditor() {
        guard let editor = textEditor, let id = editingAnnotationID, let annotation = store.annotation(id) else { return }
        let zoom = store.camera.zoom
        styleTextEditor()
        if annotation.kind.isShape {
            let rect = store.camera.toScreen(annotation.rect)
            let size = TextMetrics.size(text: editor.string, style: annotation.renderStyle)
            let height = min(rect.height, size.height * zoom)
            editor.textContainerInset = .zero
            editor.textContainer?.containerSize = CGSize(width: rect.width * 0.88, height: CGFloat.greatestFiniteMagnitude)
            editor.frame = CGRect(x: rect.minX + rect.width * 0.06, y: rect.midY - height / 2, width: rect.width * 0.88, height: max(height, 20))
        } else {
            let size = TextMetrics.size(text: editor.string + " ", style: annotation.renderStyle)
            let origin = store.camera.toScreen(annotation.rect.origin)
            editor.textContainerInset = CGSize(width: TextMetrics.padding * zoom, height: TextMetrics.padding * zoom)
            editor.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            editor.frame = CGRect(origin: origin, size: CGSize(width: size.width * zoom + 8, height: size.height * zoom))
        }
    }

    func endTextEditing() {
        guard let editor = textEditor, let id = editingAnnotationID else { return }
        let text = editor.string
        textEditor = nil
        editingAnnotationID = nil
        editor.onFinish = nil
        editor.removeFromSuperview()

        if let i = store.document.annotationIndex(id) {
            let kind = store.document.annotations[i].kind
            if kind == .text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                store.document.annotations.remove(at: i)
                store.selection.remove(id)
            } else {
                store.document.annotations[i].text = text
                if kind == .text { store.document.annotations[i].rect.size = TextMetrics.size(of: store.document.annotations[i]) }
            }
        }
        // New text belongs to the tab it was written on or beside.
        if store.document.annotation(id) != nil, textEditBaseline?.annotation(id) == nil { store.attachDrawings([id]) }
        if let baseline = textEditBaseline { store.commit("Edit Text", from: baseline) }
        textEditBaseline = nil
        window?.makeFirstResponder(self)
        setNeedsRedraw()
    }
}

extension CanvasView: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let editor = textEditor, let id = editingAnnotationID, let i = store.document.annotationIndex(id) else { return }
        store.document.annotations[i].text = editor.string
        if store.document.annotations[i].kind == .text {
            store.document.annotations[i].rect.size = TextMetrics.size(of: store.document.annotations[i])
        }
        positionTextEditor()
        overlay.needsDisplay = true
    }
}
