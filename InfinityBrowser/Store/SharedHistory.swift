import AppKit
import CanvasCore

/// Browsing history for address bar suggestions, shared by every window. Kept in History.json in
/// the data folder.
@MainActor
final class SharedHistory {
    private(set) var entries = BrowsingHistory()
    /// Bumped on every change, so suggestion indexes know when to rebuild.
    private(set) var version = 0
    let url: URL
    private let settings: ConfigStore
    private let writer = SaveQueue()
    private var pendingSave: DispatchWorkItem?
    private var dirty = false

    private var browser: AppConfig.Browser { settings.config.browser }

    init(directory: URL, settings: ConfigStore) {
        url = directory.appendingPathComponent("History.json")
        self.settings = settings
        load()
    }

    private func load() {
        guard browser.keepHistory else { return }
        let url = url
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? Data(contentsOf: url), let loaded = try? JSONDecoder.history.decode(BrowsingHistory.self, from: data) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Visits recorded while loading are replayed on top.
                let recent = self.entries
                self.entries = loaded
                for entry in recent.entries.values {
                    self.entries.record(url: entry.url, title: entry.title, at: entry.lastVisit, limit: self.browser.historyLimit)
                }
                self.version &+= 1
            }
        }
    }

    /// A page finished loading (`countVisit`), or its title changed later.
    func record(url: String, title: String, countVisit: Bool = true) {
        guard browser.keepHistory,
              entries.record(url: url, title: title, countVisit: countVisit, limit: browser.historyLimit) else { return }
        version &+= 1
        dirty = true
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save(synchronously: false) }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func save(synchronously: Bool) {
        guard dirty, browser.keepHistory else { return }
        dirty = false
        pendingSave?.cancel()
        guard let data = try? JSONEncoder.history.encode(entries) else { return }
        writer.write(data, to: url, synchronously: synchronously)
    }

    func forget() {
        guard !entries.isEmpty || dirty || FileManager.default.fileExists(atPath: url.path) else { return }
        entries = BrowsingHistory()
        version &+= 1
        dirty = false
        pendingSave?.cancel()
        writer.remove(url)
    }
}
