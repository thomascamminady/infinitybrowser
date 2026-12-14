import AppKit
import CanvasCore

/// A tab growing from its place on the canvas to fill the window (or shrinking back).
struct FocusTransition {
    let id: UUID
    let entering: Bool
    let from: CGRect
    let to: CGRect
    /// The page keeps its canvas width during the flight, so its text doesn't reflow every frame.
    let worldWidth: CGFloat
    let start: CFTimeInterval
    let duration: CFTimeInterval
}

extension CanvasView {
    /// Where a focused tab goes: the whole window below the focus bar (and the canvas bar), at 100%.
    var focusRect: CGRect {
        let top = min(store.focusBarHeight + store.canvasBarHeight, bounds.height / 2)
        return CGRect(x: 0, y: top, width: bounds.width, height: max(1, bounds.height - top))
    }

    /// The focus bar (or the canvas bar, when there is one) sits in the title bar, beside the
    /// traffic lights.
    func updateFocusBarMetrics() {
        guard let window else { return }
        let fullScreen = window.styleMask.contains(.fullScreen)
        let titleBar = window.frame.height - window.contentLayoutRect.height
        let height = (fullScreen ? 32 : max(32, titleBar)).rounded()
        let inset = fullScreen ? 12 : ((window.standardWindowButton(.zoomButton)?.frame.maxX).map { $0 + 14 } ?? 80)
        if store.focusBarHeight != height { store.focusBarHeight = height }
        if store.focusBarLeadingInset != inset { store.focusBarLeadingInset = inset }
    }

    /// Focus mode at rest: only the focused tab is shown, filling the window at its real size.
    func layoutFocusedTab(_ id: UUID) {
        guard let node = store.node(id), let view = nodeViews[id] else {
            // The tab went away (closed, undone). Closing usually switches to the parent right
            // after this layout pass, so only leave focus mode if that didn't happen.
            DispatchQueue.main.async { [weak self] in
                guard let store = self?.store, let current = store.focusModeTabID, store.node(current) == nil else { return }
                store.exitFocusMode(animated: false)
            }
            return
        }
        for (other, otherView) in nodeViews where other != id && !otherView.isHidden { otherView.isHidden = true }
        if view.isHidden { view.isHidden = false }
        if !overlay.isHidden { overlay.isHidden = true }
        focusBackdrop.isHidden = true
        view.alphaValue = 1
        view.isFocusModeView = true
        view.setSnapshotMode(false)
        view.loadIfNeeded(url: node.url)
        view.lastSeen = CACurrentMediaTime()
        let rect = focusRect
        view.place(screenFrame: rect, worldSize: rect.size)
        view.header.update(childCount: store.structure.childCounts[id] ?? 0, collapsed: node.isCollapsed)
        view.updateIdentity(label: node.label, color: node.color, title: node.displayTitle)
    }

    /// The store entered focus mode on `new`, or left it from `old` (going to `exitCamera`).
    func focusModeDidChange(from old: UUID?, to new: UUID?, exitCamera: Camera?, animated: Bool) {
        finishFocusTransition()
        let duration = animated && !reduceMotion ? config.focusMode.animationDuration : 0
        let now = CACurrentMediaTime()
        if let new {
            bringToFront(new)
            cancelCameraAnimation()
            guard duration > 0.01, let node = store.node(new), let view = nodeViews[new] else {
                layoutNodeViews()
                makeFocusedPageFirstResponder()
                return
            }
            var from = store.camera.toScreen(displayFrame(node))
            let to = focusRect
            // A tab that is off screen (the switcher, ⌃Tab) zooms in from the middle instead.
            if from.intersection(bounds).width * from.intersection(bounds).height < 0.3 * from.width * from.height || view.isHidden {
                from = to.insetBy(dx: to.width * 0.1, dy: to.height * 0.1)
            }
            focusTransition = FocusTransition(id: new, entering: true, from: from, to: to, worldWidth: node.frame.width,
                                              start: now, duration: duration)
            showBackdrop(below: view, alpha: 0)
        } else if let old {
            if let exitCamera {
                cancelCameraAnimation()
                store.camera = exitCamera
            }
            overlay.isHidden = false
            nodeViews[old]?.isFocusModeView = false
            guard duration > 0.01, let node = store.node(old), let view = nodeViews[old] else {
                layoutNodeViews()
                setNeedsRedraw()
                window?.makeFirstResponder(self)
                return
            }
            focusTransition = FocusTransition(id: old, entering: false, from: focusRect, to: store.camera.toScreen(displayFrame(node)),
                                              worldWidth: node.frame.width, start: now, duration: duration)
            showBackdrop(below: view, alpha: 1)
            setNeedsRedraw()
        }
        startDisplayLink()
        layoutNodeViews()
    }

    /// Another tab takes the window (tree bar, ⌃Tab, closing the focused tab).
    func focusModeSwitched(from old: UUID, to new: UUID) {
        finishFocusTransition()
        nodeViews[old]?.isFocusModeView = false
        bringToFront(new)
        if !reduceMotion, let layer = nodeLayer.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.16
            layer.add(fade, forKey: "focusSwitch")
        }
        layoutNodeViews()
        makeFocusedPageFirstResponder()
    }

    func placeDuringFocusTransition(_ view: NodeView, _ t: FocusTransition, now: CFTimeInterval) {
        let e = Easing.inOutCubic((now - t.start) / t.duration)
        let a = t.from, b = t.to
        let rect = CGRect(x: a.minX + (b.minX - a.minX) * e, y: a.minY + (b.minY - a.minY) * e,
                          width: max(1, a.width + (b.width - a.width) * e), height: max(1, a.height + (b.height - a.height) * e))
        if view.isHidden { view.isHidden = false }
        view.alphaValue = 1
        view.setSnapshotMode(false)
        // Same aspect as on screen, so the page scales without stretching.
        view.place(screenFrame: rect, worldSize: CGSize(width: t.worldWidth, height: t.worldWidth * rect.height / rect.width))
        focusBackdrop.alphaValue = t.entering ? e : 1 - e
        overlay.alphaValue = t.entering ? 1 - e : e
    }

    func stepFocusTransition(now: CFTimeInterval) {
        guard let t = focusTransition else { return }
        if now - t.start >= t.duration {
            finishFocusTransition()
        } else {
            layoutNodeViews()
        }
    }

    /// Jumps a running transition to its end state.
    func finishFocusTransition() {
        guard let t = focusTransition else { return }
        focusTransition = nil
        focusBackdrop.isHidden = true
        focusBackdrop.removeFromSuperview()
        overlay.alphaValue = 1
        if store.focusModeTabID != nil {
            layoutNodeViews()
            makeFocusedPageFirstResponder()
        } else {
            nodeViews[t.id]?.isFocusModeView = false
            overlay.isHidden = false
            layoutNodeViews()
            setNeedsRedraw()
            // Canvas shortcuts work again, unless the user is typing an address.
            if let responder = window?.firstResponder as? NSView, let view = nodeViews[t.id],
               responder.isDescendant(of: view.webView) {
                window?.makeFirstResponder(self)
            }
        }
    }

    private func showBackdrop(below view: NSView, alpha: CGFloat) {
        var color = CGColor(gray: 1, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance { color = Theme.canvasBackground.cgColor }
        focusBackdrop.layer?.backgroundColor = color
        focusBackdrop.frame = bounds
        nodeLayer.addSubview(focusBackdrop, positioned: .below, relativeTo: view)
        focusBackdrop.isHidden = false
        focusBackdrop.alphaValue = alpha
    }

    /// Keys go to the page, as in any browser, unless something in the tab (its address field) has them.
    func makeFocusedPageFirstResponder() {
        guard let id = store.focusModeTabID, let view = nodeViews[id], let window else { return }
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: view) { return }
        window.makeFirstResponder(view.webView)
    }

    // MARK: Gestures

    /// In focus mode pages get every scroll; pinching in goes back to the canvas.
    func handleFocusModeGesture(_ event: NSEvent) -> Bool {
        guard event.type == .magnify, config.focusMode.pinch else { return false }
        switch event.phase {
        case .began, .mayBegin: focusPinch = (nil, 0, false)
        case .ended, .cancelled:
            focusPinch = (nil, 0, false)
            return true
        default: break
        }
        focusPinch.amount += event.magnification
        if !focusPinch.fired, focusPinch.amount < -0.15, focusTransition == nil, store.focusModeTabID != nil {
            focusPinch.fired = true
            store.exitFocusMode()
        }
        return true
    }

    /// Pinching out on a tab that already fills the window means "let me read this": focus it.
    /// Returns true when it entered focus mode.
    func notePinchIntoTab(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard config.focusMode.pinch else { return false }
        switch event.phase {
        case .began, .mayBegin, .ended, .cancelled:
            focusPinch = (nil, 0, false)
            return false
        default: break
        }
        guard event.magnification > 0, !focusPinch.fired, let superview,
              let view = nodeView(containing: hitTest(convert(point, to: superview))), let node = store.node(view.nodeID)
        else { focusPinch.amount = 0; return false }
        let screen = store.camera.toScreen(node.frame)
        guard screen.width >= bounds.width * 0.95 || screen.height >= bounds.height * 0.95 else {
            focusPinch.amount = 0
            return false
        }
        if focusPinch.id != node.id { focusPinch = (node.id, 0, false) }
        focusPinch.amount += event.magnification
        guard focusPinch.amount > 0.25 else { return false }
        focusPinch.fired = true
        store.enterFocusMode(node.id)
        return true
    }
}
