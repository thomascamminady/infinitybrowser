import CoreGraphics
import Foundation

/// Maps between world coordinates (the infinite canvas) and screen coordinates (the view).
///
/// Both coordinate systems are y-down. `origin` is the world point shown at the view's top-left corner.
public struct Camera: Codable, Equatable, Sendable {
    /// Absolute limits. The configurable range (`camera.minZoom`/`camera.maxZoom`) lies within these.
    public static let minZoom: CGFloat = 0.02
    public static let maxZoom: CGFloat = 8
    public static let defaultZoomRange: ClosedRange<CGFloat> = 0.04 ... 4

    public var origin: CGPoint
    public var zoom: CGFloat

    public init(origin: CGPoint = .zero, zoom: CGFloat = 1) {
        self.origin = origin
        self.zoom = clamp(zoom, Camera.minZoom, Camera.maxZoom)
    }

    public func toScreen(_ point: CGPoint) -> CGPoint { (point - origin) * zoom }
    public func toWorld(_ point: CGPoint) -> CGPoint { point / zoom + origin }

    /// World → screen as an affine transform (for drawing world-space paths).
    public var transform: CGAffineTransform {
        CGAffineTransform(scaleX: zoom, y: zoom).translatedBy(x: -origin.x, y: -origin.y)
    }

    public func toScreen(_ rect: CGRect) -> CGRect {
        CGRect(origin: toScreen(rect.origin), size: rect.size * zoom)
    }

    public func toWorld(_ rect: CGRect) -> CGRect {
        CGRect(origin: toWorld(rect.origin), size: rect.size / zoom)
    }

    public func visibleWorldRect(viewSize: CGSize) -> CGRect {
        CGRect(origin: origin, size: viewSize / zoom)
    }

    /// World point at the center of a view of the given size.
    public func worldCenter(viewSize: CGSize) -> CGPoint {
        toWorld(CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    /// Pans by a delta expressed in screen points (content follows the fingers).
    public mutating func pan(byScreenDelta delta: CGPoint) {
        origin = origin - delta / zoom
    }

    /// Changes the zoom while keeping the world point under `anchor` (screen coordinates) fixed.
    public mutating func setZoom(_ newZoom: CGFloat, anchor: CGPoint, range: ClosedRange<CGFloat> = Camera.defaultZoomRange) {
        let world = toWorld(anchor)
        zoom = clamp(clamp(newZoom, range.lowerBound, range.upperBound), Camera.minZoom, Camera.maxZoom)
        origin = world - anchor / zoom
    }

    /// A camera that centers `rect` in a view of `viewSize`, leaving `padding` screen points around it.
    public static func fitting(
        _ rect: CGRect,
        viewSize: CGSize,
        padding: CGFloat = 60,
        maxZoom: CGFloat = 1,
        minZoom: CGFloat = Camera.defaultZoomRange.lowerBound
    ) -> Camera {
        guard !rect.isNull, rect.width > 0 || rect.height > 0 else {
            return Camera(origin: rect.origin - CGPoint(x: viewSize.width / 2, y: viewSize.height / 2), zoom: 1)
        }
        let availableWidth = max(viewSize.width - 2 * padding, 40)
        let availableHeight = max(viewSize.height - 2 * padding, 40)
        let zoomX = rect.width > 0 ? availableWidth / rect.width : .infinity
        let zoomY = rect.height > 0 ? availableHeight / rect.height : .infinity
        let zoom = clamp(max(min(zoomX, zoomY, maxZoom), minZoom), Camera.minZoom, Camera.maxZoom)
        let origin = CGPoint(
            x: rect.midX - viewSize.width / 2 / zoom,
            y: rect.midY - viewSize.height / 2 / zoom
        )
        return Camera(origin: origin, zoom: zoom)
    }

    /// Interpolates smoothly between two cameras: the view center moves linearly while zoom
    /// changes geometrically, which feels natural when flying across the canvas.
    public func interpolated(to target: Camera, t: CGFloat, viewSize: CGSize) -> Camera {
        let fromCenter = worldCenter(viewSize: viewSize)
        let toCenter = target.worldCenter(viewSize: viewSize)
        let center = fromCenter.lerp(to: toCenter, t)
        let z = exp(log(zoom) + (log(target.zoom) - log(zoom)) * t)
        let origin = CGPoint(x: center.x - viewSize.width / 2 / z, y: center.y - viewSize.height / 2 / z)
        return Camera(origin: origin, zoom: z)
    }
}
