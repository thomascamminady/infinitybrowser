import AppKit

/// Soft tab shadows drawn from a pre-blurred nine-slice sprite.
///
/// A live Core Graphics shadow blurs the whole area under the tabs on every frame, which costs
/// several milliseconds while panning. The sprite is blurred once per style and then stretched
/// around each tab, so a frame only pays for a few small image draws per visible tab.
@MainActor
final class ShadowSprite {
    struct Style: Equatable {
        /// Corner radius of the tab, in world points.
        var cornerRadius: CGFloat
        /// Blur at 100% zoom, in world points.
        var blur: CGFloat
        var opacity: CGFloat
        var backingScale: CGFloat
    }

    private var style: Style?
    /// Top-left, top, top-right, left, center, right, bottom-left, bottom, bottom-right.
    private var slices: [CGImage] = []
    /// World-space distance from the sprite's outer edge to where its middle strip starts.
    private var cap: CGFloat = 0
    /// World-space distance the shadow reaches outside the tab.
    private var spread: CGFloat = 0

    /// Draws the shadow of each screen rect. `zoom` scales the blur like the tabs; `offset` is in screen points.
    func draw(_ rects: [CGRect], in ctx: CGContext, style: Style, zoom: CGFloat, offset: CGFloat) {
        guard !rects.isEmpty else { return }
        prepare(style)
        guard slices.count == 9 else { return }
        let capOnScreen = cap * zoom, spreadOnScreen = spread * zoom
        ctx.saveGState()
        ctx.interpolationQuality = .low
        for rect in rects {
            let outer = rect.insetBy(dx: -spreadOnScreen, dy: -spreadOnScreen).offsetBy(dx: 0, dy: offset)
            // Too small for the corners: the shadow would be invisible anyway.
            guard outer.width > 2 * capOnScreen, outer.height > 2 * capOnScreen else { continue }
            let xs = [outer.minX, outer.minX + capOnScreen, outer.maxX - capOnScreen, outer.maxX]
            let ys = [outer.minY, outer.minY + capOnScreen, outer.maxY - capOnScreen, outer.maxY]
            for row in 0..<3 {
                for column in 0..<3 where !(row == 1 && column == 1) {
                    let piece = CGRect(x: xs[column], y: ys[row], width: xs[column + 1] - xs[column], height: ys[row + 1] - ys[row])
                    // Images draw bottom-up into the flipped canvas; the sprite is symmetric, so
                    // the mirrored row lands the right way up.
                    ctx.draw(slices[(2 - row) * 3 + column], in: piece)
                }
            }
        }
        ctx.restoreGState()
    }

    private func prepare(_ style: Style) {
        guard style != self.style else { return }
        self.style = style
        slices = []
        let radius = max(0, style.cornerRadius), blur = max(1, style.blur)
        spread = ceil(blur * 1.25)
        // The middle strip must sit where the shadow no longer depends on the corner.
        cap = spread + radius + blur
        let inner = 2 * (radius + blur) + 2
        let size = 2 * spread + inner
        let scale = style.backingScale
        let pixels = Int((size * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.scaleBy(x: scale, y: scale)
        // Draw the shape far outside the bitmap and cast its shadow back in, so only the shadow remains.
        let shape = CGRect(x: spread, y: spread, width: inner, height: inner)
        let away = size * 4
        ctx.setShadow(offset: CGSize(width: away * scale, height: 0), blur: blur * scale,
                      color: NSColor.black.withAlphaComponent(style.opacity).cgColor)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.addPath(CGPath(roundedRect: shape.offsetBy(dx: -away, dy: 0), cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        guard let image = ctx.makeImage() else { return }
        let edges = [0, cap, size - cap, size].map { ($0 * scale).rounded() }
        for row in 0..<3 {
            for column in 0..<3 {
                let crop = CGRect(x: edges[column], y: edges[row], width: edges[column + 1] - edges[column], height: edges[row + 1] - edges[row])
                guard let piece = image.cropping(to: crop) else { slices = []; return }
                slices.append(piece)
            }
        }
    }
}
