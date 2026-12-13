import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct CameraTests {
    @Test func roundTripsBetweenWorldAndScreen() {
        let camera = Camera(origin: CGPoint(x: 100, y: -50), zoom: 0.5)
        let world = CGPoint(x: 340, y: 210)
        let back = camera.toWorld(camera.toScreen(world))
        #expect(abs(back.x - world.x) < 1e-9 && abs(back.y - world.y) < 1e-9)
    }

    @Test func zoomKeepsAnchorFixed() {
        var camera = Camera(origin: .zero, zoom: 1)
        let anchor = CGPoint(x: 200, y: 150)
        let before = camera.toWorld(anchor)
        camera.setZoom(2.5, anchor: anchor)
        let after = camera.toWorld(anchor)
        #expect(abs(before.x - after.x) < 1e-9 && abs(before.y - after.y) < 1e-9)
        #expect(camera.zoom == 2.5)
    }

    @Test func zoomIsClampedToTheConfiguredRange() {
        var camera = Camera()
        camera.setZoom(100, anchor: .zero)
        #expect(camera.zoom == Camera.defaultZoomRange.upperBound)
        camera.setZoom(0, anchor: .zero)
        #expect(camera.zoom == Camera.defaultZoomRange.lowerBound)
        camera.setZoom(100, anchor: .zero, range: 0.1 ... 2)
        #expect(camera.zoom == 2)
        camera.setZoom(100, anchor: .zero, range: 0.1 ... 100)
        #expect(camera.zoom == Camera.maxZoom)
    }

    @Test func fittingRespectsMinimumZoom() {
        let huge = CGRect(x: 0, y: 0, width: 1e7, height: 1e7)
        let camera = Camera.fitting(huge, viewSize: CGSize(width: 800, height: 600), minZoom: 0.1)
        #expect(camera.zoom == 0.1)
    }

    @Test func panMovesContentWithTheFingers() {
        var camera = Camera(origin: .zero, zoom: 2)
        let world = CGPoint(x: 10, y: 10)
        let before = camera.toScreen(world)
        camera.pan(byScreenDelta: CGPoint(x: 30, y: -20))
        let after = camera.toScreen(world)
        #expect(abs(after.x - before.x - 30) < 1e-9 && abs(after.y - before.y + 20) < 1e-9)
    }

    @Test func fittingCentersRect() {
        let rect = CGRect(x: 1000, y: 500, width: 400, height: 200)
        let viewSize = CGSize(width: 800, height: 600)
        let camera = Camera.fitting(rect, viewSize: viewSize, padding: 0, maxZoom: 10)
        #expect(camera.zoom == 2)
        let center = camera.toScreen(rect.center)
        #expect(abs(center.x - 400) < 1e-9 && abs(center.y - 300) < 1e-9)
    }

    @Test func interpolationHitsEndpoints() {
        let size = CGSize(width: 800, height: 600)
        let a = Camera(origin: .zero, zoom: 1)
        let b = Camera(origin: CGPoint(x: 500, y: 300), zoom: 0.25)
        #expect(a.interpolated(to: b, t: 0, viewSize: size).zoom == 1)
        let end = a.interpolated(to: b, t: 1, viewSize: size)
        #expect(abs(end.zoom - 0.25) < 1e-9)
        #expect(abs(end.origin.x - 500) < 1e-6 && abs(end.origin.y - 300) < 1e-6)
    }
}
