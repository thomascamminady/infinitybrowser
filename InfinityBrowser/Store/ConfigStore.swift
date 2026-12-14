import AppKit
import CanvasCore
import Observation

/// Where the app keeps its files. Tests and benchmarks run against temporary folders so they never
/// touch the real canvas or config.
struct AppEnvironment {
    var dataDirectory: URL
    var configURL: URL
    var isTesting = false
    var benchmark: BenchmarkRequest?
    /// The canvas a window shows. Settings and history are shared; each canvas has its own files.
    var canvasID = CanvasLibrary.mainID
    /// Tests, benchmarks and runs on a scratch folder (`INFINITYBROWSER_DATA_DIR`) keep the
    /// password key next to their data instead of in your keychain.
    var keepsPasswordKeyInDataFolder = false

    var canvasDirectory: URL { CanvasLibrary.directory(for: canvasID, in: dataDirectory) }

    func forCanvas(_ id: String) -> AppEnvironment {
        var copy = self
        copy.canvasID = id
        return copy
    }

    /// Benchmarks can force live pages at every zoom to measure the worst case.
    var allowSnapshots: Bool { benchmark?.liveBelowZoom != true }

    struct BenchmarkRequest {
        var tabs: Int
        var output: URL?
        var liveBelowZoom: Bool
    }

    static let current: AppEnvironment = {
        let info = ProcessInfo.processInfo
        let arguments = info.arguments
        let environment = info.environment
        var benchmark: BenchmarkRequest?
        if let i = arguments.firstIndex(of: "--benchmark") {
            let tabs = arguments.indices.contains(i + 1) ? Int(arguments[i + 1]) ?? 200 : 200
            let output = arguments.firstIndex(of: "--benchmark-output").flatMap { j in
                arguments.indices.contains(j + 1) ? URL(fileURLWithPath: arguments[j + 1]) : nil
            }
            benchmark = BenchmarkRequest(tabs: tabs, output: output, liveBelowZoom: arguments.contains("--no-snapshots"))
        }
        let isTesting = environment["INFINITYBROWSER_TESTING"] == "1" || NSClassFromString("XCTestCase") != nil
        if isTesting || benchmark != nil {
            let scratch = FileManager.default.temporaryDirectory
                .appending(path: "InfinityBrowser-\(isTesting ? "tests" : "benchmark")-\(UUID().uuidString)", directoryHint: .isDirectory)
            let configURL = scratch.appending(path: "config.json")
            // Benchmarks can compare settings: INFINITYBROWSER_BENCHMARK_CONFIG holds config JSON.
            if benchmark != nil, let text = environment["INFINITYBROWSER_BENCHMARK_CONFIG"] {
                try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                try? text.write(to: configURL, atomically: true, encoding: .utf8)
            }
            return AppEnvironment(dataDirectory: scratch, configURL: configURL, isTesting: isTesting, benchmark: benchmark,
                                  keepsPasswordKeyInDataFolder: true)
        }
        let data = environment["INFINITYBROWSER_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "InfinityBrowser", directoryHint: .isDirectory)
        let config = environment["INFINITYBROWSER_CONFIG"].map { URL(fileURLWithPath: $0) }
            ?? realHomeDirectory.appending(path: ".config/infinitybrowser/config.json")
        return AppEnvironment(dataDirectory: data, configURL: config,
                              keepsPasswordKeyInDataFolder: environment["INFINITYBROWSER_DATA_DIR"] != nil)
    }()

    /// A fresh temporary environment, optionally with a config file already in place.
    static func testing(config text: String? = nil) -> AppEnvironment {
        let scratch = FileManager.default.temporaryDirectory
            .appending(path: "InfinityBrowser-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let configURL = scratch.appending(path: "config.json")
        if let text { try? text.write(to: configURL, atomically: true, encoding: .utf8) }
        return AppEnvironment(dataDirectory: scratch, configURL: configURL, isTesting: true, keepsPasswordKeyInDataFolder: true)
    }

    /// The user's real home folder (inside the sandbox, `homeDirectoryForCurrentUser` is the container).
    static var realHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}

/// The config file: loaded at launch, created with every setting documented if missing, and
/// reloaded whenever it is saved. A broken file never breaks the app: the last good config stays
/// active and the problems are shown in a banner.
@MainActor
@Observable
final class ConfigStore {
    private(set) var config: AppConfig = .default
    private(set) var issues: [ConfigIssue] = []
    /// Bumped on every successful reload, so views can react to "config changed".
    private(set) var generation = 0
    var showIssues = false

    @ObservationIgnored let fileURL: URL
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var sources: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var pendingReload: Task<Void, Never>?
    @ObservationIgnored private var listeners: [(AppConfig, AppConfig) -> Void] = []
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private var started = false

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Registers a callback for config changes (old, new).
    func onChange(_ listener: @escaping (AppConfig, AppConfig) -> Void) {
        listeners.append(listener)
    }

    /// Loads the file, creating it from the template first if it doesn't exist. Every window
    /// shares one config; only the first call does anything.
    func start(watch: Bool = true) {
        guard !started else { return }
        started = true
        createIfMissing()
        reload(force: true)
        guard watch else { return }
        startWatching()
        // Catch edits made while file events were missed (e.g. the folder was replaced).
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func createIfMissing() {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ConfigTemplate.render().write(to: fileURL, atomically: true, encoding: .utf8)
        } catch {
            issues = [ConfigIssue(severity: .warning, message: "couldn't create \(fileURL.path): \(error.localizedDescription)")]
            showIssues = true
        }
    }

    /// Re-reads the file. Without `force`, nothing happens when the text is unchanged.
    func reload(force: Bool = false) {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                issues = [ConfigIssue(severity: .error, message: "couldn't read \(fileURL.path)")]
                showIssues = true
            }
            return
        }
        guard force || text != lastText else { return }
        lastText = text
        apply(ConfigLoader.load(text, fallback: config))
    }

    /// Applies config text directly (used by tests and the benchmark).
    func apply(text: String) {
        lastText = text
        apply(ConfigLoader.load(text, fallback: config))
    }

    private func apply(_ result: ConfigLoadResult) {
        let oldIssues = issues
        issues = result.issues
        showIssues = !result.issues.isEmpty
        let old = config
        guard result.config != old || result.issues != oldIssues else { return }
        if result.config != old {
            config = result.config
            generation += 1
        }
        // Listeners also hear about new problems, so a broken file is reported right away.
        for listener in listeners { listener(old, result.config) }
    }

    // MARK: Watching

    /// Watches both the folder (editors that save by replacing the file) and the file itself
    /// (editors that write in place). Bursts of events are coalesced.
    private func startWatching() {
        stopWatching()
        let directory = fileURL.deletingLastPathComponent()
        for (url, mask) in [(directory, DispatchSource.FileSystemEvent.write),
                            (fileURL, [.write, .extend, .rename, .delete] as DispatchSource.FileSystemEvent)] {
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleReload() }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    private func stopWatching() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            self.reload()
            // The file may have been replaced: watch the new one.
            self.startWatching()
        }
    }

    // MARK: Actions

    func openInEditor() {
        createIfMissing()
        NSWorkspace.shared.open(fileURL)
    }

    func revealInFinder() {
        createIfMissing()
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    /// Replaces the file with the documented defaults, keeping the old one next to it.
    func resetToDefaults() {
        let backup = fileURL.deletingPathExtension().appendingPathExtension("previous.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: fileURL, to: backup)
        try? ConfigTemplate.render().write(to: fileURL, atomically: true, encoding: .utf8)
        reload(force: true)
    }
}
