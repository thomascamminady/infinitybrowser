import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct DemoCanvasTests {
    @Test func theScreenshotCanvasIsTheSameEveryTime() {
        let a = SyntheticCanvas.demo(), b = SyntheticCanvas.demo()
        #expect(a.nodes.map(\.frame) == b.nodes.map(\.frame))
        #expect(a.annotations.map(\.bounds) == b.annotations.map(\.bounds))
    }

    @Test func nothingOnTheScreenshotCanvasOverlaps() {
        let doc = SyntheticCanvas.demo()
        #expect(doc.nodes.count == 8 && doc.groups.count == 1)
        let frames = doc.nodes.map(\.frame)
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] { #expect(!a.intersects(b)) }
        }
        for annotation in doc.annotations {
            #expect(!frames.contains { $0.intersects(annotation.bounds) }, "\(annotation.kind) covers a tab")
        }
    }
}
