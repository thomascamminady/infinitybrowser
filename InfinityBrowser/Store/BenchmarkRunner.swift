import AppKit
import CanvasCore

/// `--benchmark N`: loads a synthetic canvas with N tabs, scripts panning, zooming, dragging and
/// tidying, measures how evenly frames arrive and how long drawing takes, prints a report and quits.
/// Runs against a temporary folder, so it never touches the real canvas.
@MainActor
final class BenchmarkRunner {
    struct Phase {
        let name: String
        let duration: CFTimeInterval
        let setup: @MainActor (CanvasStore) -> Void
        let step: @MainActor (CanvasStore, _ t: CFTimeInterval) -> Void
    }

    struct PhaseResult: Codable {
        var name: String
        var frames: Int
        var fps: Double
        var intervalP50: Double
        var intervalP95: Double
        var intervalP99: Double
        var droppedFrames: Int
        var drawP50: Double
        var drawP95: Double
        var layoutP50: Double
        var layoutP95: Double
        /// Main-thread time to update and draw one frame (independent of the display).
        var workP50: Double
        var workP95: Double
        var workMax: Double
    }

    struct Report: Codable {
        var tabs: Int
        var drawings: Int
        var displayRefreshHz: Double
        var snapshots: Bool
        /// "display" when paced by the screen, "timer" when the screen was off or the window hidden.
        var clock: String
        var phases: [PhaseResult]
    }

    private static var current: BenchmarkRunner?

    let store: CanvasStore
    let request: AppEnvironment.BenchmarkRequest
    private var phases: [Phase] = []
    private var phaseIndex = -1
    private var phaseStart: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var work: [Double] = []
    private var timer: Timer?
    private var displayTicks = 0
    private var tidySteps = 0
    /// Keeps App Nap from throttling the run while the window is in the background.
    private var activity: NSObjectProtocol?
    private var lastTimestamp: CFTimeInterval = 0
    private var drawStart = 0
    private var layoutStart = 0
    private var results: [PhaseResult] = []
    private let refreshInterval: Double

    static func trace(_ message: String) {
        FileHandle.standardError.write(Data("[benchmark] \(message)\n".utf8))
    }

    static func start(_ request: AppEnvironment.BenchmarkRequest, store: CanvasStore) {
        trace("waiting for window: \(store.canvas?.window != nil)")
        guard store.canvas?.window != nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { start(request, store: store) }
            return
        }
        // Frames only arrive while the window is on screen, so bring it forward.
        NSApp.activate()
        store.canvas?.window?.makeKeyAndOrderFront(nil)
        let runner = BenchmarkRunner(request: request, store: store)
        current = runner
        runner.begin()
        // No display frames (screen asleep, window hidden)? Drive the run from a timer instead.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard runner.displayTicks == 0, runner.phases.indices.contains(runner.phaseIndex) else { return }
            trace("no display frames; using a 120 Hz timer")
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
                MainActor.assumeIsolated { runner.advance(timestamp: CACurrentMediaTime()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            runner.timer = timer
        }
    }

    private init(request: AppEnvironment.BenchmarkRequest, store: CanvasStore) {
        self.request = request
        self.store = store
        refreshInterval = (NSScreen.main?.minimumRefreshInterval).map { $0 * 1000 } ?? 1000.0 / 60
    }

    private func begin() {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
                                                         reason: "Rendering benchmark")
        let count = max(1, request.tabs)
        var doc = SyntheticCanvas.make(count: count, trees: max(1, count / 30), drawings: count / 4, seed: 42, url: "")
        doc.camera = store.camera
        store.document = doc
        store.selection = []
        store.canvas?.syncNodes()
        guard let bounds = store.contentBounds else { return finish() }
        let center = bounds.center

        func centered(_ point: CGPoint, zoom: CGFloat) -> Camera {
            Camera(origin: CGPoint(x: point.x - store.viewSize.width / 2 / zoom, y: point.y - store.viewSize.height / 2 / zoom), zoom: zoom)
        }
        let dragIDs = Set(doc.nodes.shuffled().prefix(25).map(\.id))
        var dragBase: CanvasDocument?

        phases = [
            Phase(name: "warm-up", duration: 2, setup: { $0.camera = $0.fittingCamera(bounds) }, step: { _, _ in }),
            Phase(name: "pan at 100%", duration: 4, setup: { $0.camera = centered(center, zoom: 1) }, step: { store, t in
                let angle = t / 3 * 2 * .pi
                store.camera = centered(center + CGPoint(x: cos(angle) * 1500, y: sin(angle) * 1000), zoom: 1)
            }),
            Phase(name: "zoom in/out", duration: 4, setup: { _ in }, step: { store, t in
                let low: Double = log(0.06), high: Double = log(1.2)
                let wave: Double = 0.5 + 0.5 * cos(t * Double.pi)
                store.camera = centered(center, zoom: CGFloat(exp(low + (high - low) * wave)))
            }),
            Phase(name: "pan overview", duration: 4, setup: { $0.camera = centered(center, zoom: 0.15) }, step: { store, t in
                let angle = t / 3 * 2 * .pi
                store.camera = centered(center + CGPoint(x: cos(angle) * 4000, y: sin(angle) * 2500), zoom: 0.15)
            }),
            Phase(name: "drag 25 tabs", duration: 3, setup: { store in
                store.camera = centered(center, zoom: 0.5)
                store.selection = dragIDs
                dragBase = store.document
            }, step: { store, t in
                guard let base = dragBase else { return }
                var doc = base
                store.translate(dragIDs, by: CGPoint(x: sin(t * 3) * 400, y: cos(t * 2) * 250), in: &doc)
                store.document = doc
                store.canvas?.layoutNodeViews()
                store.canvas?.setNeedsRedraw()
            }),
            Phase(name: "tidy up (animated)", duration: 3, setup: { store in
                store.selection = []
                store.tidyUp(mode: .tree, direction: .right)
            }, step: { [unowned self] store, t in
                // Each re-arrangement fires once, on the first tick past its time.
                let step = Int(t)
                if step > self.tidySteps {
                    self.tidySteps = step
                    if step == 1 { store.tidyUp(mode: .mindmap) }
                    if step == 2 { store.tidyUp(mode: .tree, direction: .down) }
                }
            }),
        ]
        store.canvas?.benchmark = self
        nextPhase(at: CACurrentMediaTime())
    }

    private func nextPhase(at timestamp: CFTimeInterval) {
        if phaseIndex >= 1 { results.append(measure(phases[phaseIndex].name)) }
        phaseIndex += 1
        Self.trace(phases.indices.contains(phaseIndex) ? "phase \(phases[phaseIndex].name)" : "done")
        guard phaseIndex < phases.count else { return finish() }
        intervals = []
        work = []
        lastTimestamp = 0
        phaseStart = timestamp
        phases[phaseIndex].setup(store)
        let frames = store.canvas?.frameTimes
        drawStart = frames?.draw.samples.count ?? 0
        layoutStart = frames?.layout.samples.count ?? 0
    }

    /// Called by the canvas's display link.
    func tick(timestamp: CFTimeInterval) {
        displayTicks += 1
        if timer == nil { advance(timestamp: timestamp) }
    }

    private func advance(timestamp: CFTimeInterval) {
        guard phases.indices.contains(phaseIndex) else { return }
        if lastTimestamp > 0 { intervals.append((timestamp - lastTimestamp) * 1000) }
        lastTimestamp = timestamp
        let t = timestamp - phaseStart
        if t >= phases[phaseIndex].duration { return nextPhase(at: timestamp) }
        let start = CACurrentMediaTime()
        phases[phaseIndex].step(store, t)
        // Draw and commit now, so the whole cost of this frame (including rasterizing) is measured here.
        store.canvas?.displayIfNeeded()
        store.minimap?.displayIfNeeded()
        CATransaction.flush()
        work.append((CACurrentMediaTime() - start) * 1000)
    }

    private func measure(_ name: String) -> PhaseResult {
        let frames = store.canvas?.frameTimes
        let draw = Array((frames?.draw.samples ?? []).dropFirst(drawStart))
        let layout = Array((frames?.layout.samples ?? []).dropFirst(layoutStart))
        let total = intervals.reduce(0, +)
        return PhaseResult(
            name: name, frames: intervals.count,
            fps: total > 0 ? Double(intervals.count) / (total / 1000) : 0,
            intervalP50: Self.percentile(intervals, 0.5), intervalP95: Self.percentile(intervals, 0.95),
            intervalP99: Self.percentile(intervals, 0.99),
            droppedFrames: intervals.reduce(0) { $0 + max(0, Int(($1 / refreshInterval).rounded()) - 1) },
            drawP50: Self.percentile(draw, 0.5), drawP95: Self.percentile(draw, 0.95),
            layoutP50: Self.percentile(layout, 0.5), layoutP95: Self.percentile(layout, 0.95),
            workP50: Self.percentile(work, 0.5), workP95: Self.percentile(work, 0.95), workMax: work.max() ?? 0
        )
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    private func finish() {
        timer?.invalidate()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        store.canvas?.benchmark = nil
        let report = Report(tabs: store.document.nodes.count, drawings: store.document.annotations.count,
                            displayRefreshHz: 1000 / refreshInterval, snapshots: store.environment.allowSnapshots,
                            clock: timer == nil ? "display" : "timer", phases: results)
        var lines = ["", "Infinity Browser benchmark: \(report.tabs) tabs, \(report.drawings) drawings, "
            + "\(Int(report.displayRefreshHz.rounded())) Hz display, paced by \(report.clock)",
                     "phase                  fps  frame p95  dropped   work p50  work p95  work max  draw p95  layout p95"]
        for r in results {
            lines.append(r.name.padding(toLength: 20, withPad: " ", startingAt: 0)
                + String(format: " %5.0f  %9.1f  %7d  %9.2f  %8.2f  %8.2f  %8.2f  %10.2f",
                         r.fps, r.intervalP95, r.droppedFrames, r.workP50, r.workP95, r.workMax, r.drawP95, r.layoutP95))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = (try? encoder.encode(report)) ?? Data()
        lines.append("BENCHMARK_JSON " + (String(data: (try? JSONEncoder().encode(report)) ?? Data(), encoding: .utf8) ?? "{}"))
        print(lines.joined(separator: "\n"))
        if let output = request.output {
            do {
                try json.write(to: output, options: .atomic)
            } catch {
                FileHandle.standardError.write(Data("Couldn't write \(output.path): \(error.localizedDescription)\n".utf8))
            }
        }
        fflush(stdout)
        NSApp.terminate(nil)
    }
}
