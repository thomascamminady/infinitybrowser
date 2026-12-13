import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

/// Time budgets for the work that happens while you interact. The budgets are generous (debug
/// builds, busy CI machines) and exist to catch accidental O(n²) regressions; `make bench` runs
/// the optimized benchmarks.
@Suite(.serialized) struct PerformanceBudgetTests {
    static let large = Fixtures.randomForest(seed: 99, count: 2000, trees: 20, collapseSome: true)

    @Test func indexingTwoThousandTabs() {
        let ms = medianMilliseconds { _ = TreeIndex(Self.large).visibleIDs }
        #expect(ms < 60, "\(ms) ms")
    }

    @Test func visibilityAndChildCounts() {
        let ms = medianMilliseconds {
            _ = Self.large.visibleNodeIDs
            _ = Self.large.childCounts
        }
        #expect(ms < 80, "\(ms) ms")
    }

    @Test(arguments: LayoutMode.allCases)
    func layingOutTwoThousandTabs(mode: LayoutMode) {
        let ms = medianMilliseconds(iterations: 3) { _ = TreeLayout(mode: mode).layout(Self.large) }
        #expect(ms < 1500, "\(mode): \(ms) ms")
    }

    @Test func routingTwoThousandEdges() {
        let index = TreeIndex(Self.large)
        let requests = [EdgeRequest](index.childIDs.flatMap { parent, children in
            children.map { EdgeRequest(child: $0, parent: parent, from: index.byID[parent]!.frame, to: index.byID[$0]!.frame) }
        })
        let ms = medianMilliseconds { _ = EdgeRouter.routes(requests, style: .curved, preferring: .horizontal) }
        #expect(ms < 100, "\(ms) ms")
    }

    @Test func savingAndLoadingALargeCanvas() throws {
        var doc = Self.large
        doc.annotations = (0 ..< 500).map { i in
            Annotation(kind: .freehand, points: (0 ..< 200).map { CGPoint(x: CGFloat($0), y: CGFloat(i)) })
        }
        var data = Data()
        let encode = medianMilliseconds(iterations: 3) { data = try! DocumentStorage.encode(doc) }
        let decode = medianMilliseconds(iterations: 3) { _ = try! DocumentStorage.decode(data) }
        #expect(encode < 1500, "encode \(encode) ms")
        #expect(decode < 1500, "decode \(decode) ms")
    }

    @Test func parsingTheConfig() {
        let text = ConfigTemplate.render()
        let ms = medianMilliseconds { _ = ConfigLoader.load(text) }
        #expect(ms < 50, "\(ms) ms")
    }

    @Test func spawningInACrowdedCanvas() {
        let doc = Fixtures.applying(TreeLayout().layout(Self.large), to: Self.large)
        let planner = SpawnPlanner(spawn: AppConfig.default.spawn, layout: AppConfig.default.layout)
        let parent = doc.nodes[0].id
        let ms = medianMilliseconds { _ = planner.frame(forChildOf: parent, size: BrowserNode.defaultSize, in: doc) }
        #expect(ms < 200, "\(ms) ms")
    }
}
