import CanvasCore
import CoreGraphics
import Foundation

// Benchmarks for the work that runs while you use the canvas. Run with `make bench`
// (`swift run -c release CanvasBench [--json results.json]`).

struct Result: Codable {
    var name: String
    var tabs: Int
    var medianMs: Double
    var p95Ms: Double
}

func measure(_ name: String, tabs: Int, iterations: Int = 15, _ body: () -> Void) -> Result {
    body() // warm up
    var samples: [Double] = []
    for _ in 0 ..< iterations {
        let start = DispatchTime.now().uptimeNanoseconds
        body()
        samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    samples.sort()
    return Result(name: name, tabs: tabs, medianMs: samples[samples.count / 2],
                  p95Ms: samples[min(samples.count - 1, Int(Double(samples.count) * 0.95))])
}

// `--demo <folder>` writes the canvas used for the README screenshots instead of benchmarking.
if let flag = CommandLine.arguments.firstIndex(of: "--demo"), flag + 1 < CommandLine.arguments.count {
    let folder = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(SyntheticCanvas.demo()).write(to: folder.appendingPathComponent("canvas.json"))
    print("Wrote \(folder.appendingPathComponent("canvas.json").path)")
    exit(0)
}

var results: [Result] = []
for count in [100, 1000, 5000] {
    let doc = SyntheticCanvas.make(count: count, trees: max(count / 50, 2), drawings: count / 4)
    let index = TreeIndex(doc)
    results.append(measure("index + visibility", tabs: count) { _ = TreeIndex(doc).visibleIDs })
    results.append(measure("child counts", tabs: count) { _ = doc.childCounts })
    for mode in LayoutMode.allCases {
        results.append(measure("layout \(mode.rawValue)", tabs: count, iterations: count > 1000 ? 5 : 15) {
            _ = TreeLayout(mode: mode).layout(index)
        })
    }
    let requests = [EdgeRequest](index.childIDs.flatMap { parent, children in
        children.map { EdgeRequest(child: $0, parent: parent, from: index.byID[parent]!.frame, to: index.byID[$0]!.frame) }
    })
    results.append(measure("route all edges", tabs: count) { _ = EdgeRouter.routes(requests, style: .curved, preferring: .horizontal) })
    results.append(measure("tree colors", tabs: count) { _ = TreeColoring.colors(for: index, palette: AppConfig.default.edges.treePalette) })
    let planner = SpawnPlanner(spawn: AppConfig.default.spawn, layout: AppConfig.default.layout)
    results.append(measure("spawn placement", tabs: count) { _ = planner.frame(forChildOf: doc.nodes[0].id, size: BrowserNode.defaultSize, in: doc) })
    var data = Data()
    results.append(measure("encode canvas", tabs: count, iterations: 5) { data = try! DocumentStorage.encode(doc) })
    results.append(measure("decode canvas", tabs: count, iterations: 5) { _ = try! DocumentStorage.decode(data) })
    print("…\(count) tabs done (\(data.count / 1024) KB on disk)")
}
var history = BrowsingHistory()
for i in 0 ..< 5000 {
    history.record(url: "https://site\(i % 400).example/articles/\(i)", title: "Article number \(i) about trees and graphs",
                   at: Date(timeIntervalSinceNow: Double(-i) * 60), limit: 10000)
}
let openTabs = (0 ..< 300).map { AddressSuggester.OpenTab(id: UUID(), url: "https://tab\($0).example", title: "Tab \($0)") }
var addressIndex = AddressIndex(openTabs: openTabs, history: history)
results.append(measure("address index (once per edit)", tabs: 5000) { addressIndex = AddressIndex(openTabs: openTabs, history: history) })
results.append(measure("address keystroke, words", tabs: 5000) { _ = addressIndex.suggest("article graphs") })
results.append(measure("address keystroke, prefix", tabs: 5000) { _ = addressIndex.suggest("site12") })
let template = ConfigTemplate.render()
results.append(measure("parse config", tabs: 0) { _ = ConfigLoader.load(template) })

let nameWidth = results.map(\.name.count).max() ?? 10
print("\n" + "benchmark".padding(toLength: nameWidth, withPad: " ", startingAt: 0) + "   tabs   median ms     p95 ms")
for r in results {
    print(r.name.padding(toLength: nameWidth, withPad: " ", startingAt: 0)
        + String(format: "  %5d  %10.3f %10.3f", r.tabs, r.medianMs, r.p95Ms))
}

let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--json"), i + 1 < arguments.count {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(results).write(to: URL(fileURLWithPath: arguments[i + 1]))
    print("\nwrote \(arguments[i + 1])")
}
