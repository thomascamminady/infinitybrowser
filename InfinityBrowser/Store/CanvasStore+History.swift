import AppKit
import CanvasCore

/// Browsing history, for address bar suggestions. Kept in History.json next to the canvas.
extension CanvasStore {
    var historyURL: URL { storage.directory.appendingPathComponent("History.json") }

    func loadHistory() {
        guard config.browser.keepHistory else { return }
        let url = historyURL
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? Data(contentsOf: url), let loaded = try? JSONDecoder.history.decode(BrowsingHistory.self, from: data) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Visits recorded while loading are replayed on top.
                let recent = self.history
                self.history = loaded
                for entry in recent.entries.values {
                    self.history.record(url: entry.url, title: entry.title, at: entry.lastVisit, limit: self.config.browser.historyLimit)
                }
                self.historyVersion &+= 1
            }
        }
    }

    /// A page finished loading in a tab (`countVisit`), or its title changed later.
    func recordVisit(url: String, title: String, countVisit: Bool = true) {
        guard config.browser.keepHistory,
              history.record(url: url, title: title, countVisit: countVisit, limit: config.browser.historyLimit) else { return }
        historyVersion &+= 1
        historyDirty = true
        historySave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveHistory(synchronously: false) }
        historySave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func saveHistory(synchronously: Bool) {
        guard historyDirty, config.browser.keepHistory else { return }
        historyDirty = false
        historySave?.cancel()
        guard let data = try? JSONEncoder.history.encode(history) else { return }
        writeFile(data, to: historyURL, synchronously: synchronously)
    }

    func forgetHistory() {
        history = BrowsingHistory()
        historyVersion &+= 1
        addressIndexCache = nil
        historyDirty = false
        historySave?.cancel()
        removeFile(historyURL)
    }

    /// History ▸ Clear: forgets visited pages and page text after asking.
    func confirmClearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear browsing history?"
        alert.informativeText = "Forgets the pages you visited and the page text kept for Find Tab. Your tabs and canvas stay as they are."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        clearHistory()
    }

    func clearHistory() {
        forgetHistory()
        forgetPageText()
    }

    /// Suggestions for an address field: open tabs (except the one being edited) and history.
    func addressSuggestions(for typed: String, editing tab: UUID?) -> AddressSuggester.Result {
        guard config.browser.addressSuggestions || config.browser.inlineCompletion else { return AddressSuggester.Result() }
        let key = addressIndexKey(editing: tab)
        let index: AddressIndex
        if let cached = addressIndexCache, cached.key == key {
            index = cached.index
        } else {
            index = AddressIndex(openTabs: openTabsForSuggestions, history: config.browser.keepHistory ? history : BrowsingHistory(), excluding: tab)
            addressIndexCache = (key, index)
        }
        var result = index.suggest(typed)
        if !config.browser.addressSuggestions { result.suggestions = [] }
        if !config.browser.inlineCompletion { result.completion = nil }
        return result
    }

    /// Builds the suggestion index in the background when an address field starts editing, so
    /// the first keystroke doesn't wait for it.
    func prepareAddressSuggestions(editing tab: UUID?) {
        guard config.browser.addressSuggestions || config.browser.inlineCompletion else { return }
        let key = addressIndexKey(editing: tab)
        if addressIndexCache?.key == key { return }
        let tabs = openTabsForSuggestions
        let history = config.browser.keepHistory ? self.history : BrowsingHistory()
        Task.detached(priority: .userInitiated) {
            let index = AddressIndex(openTabs: tabs, history: history, excluding: tab)
            await MainActor.run { [weak self] in
                guard let self, self.addressIndexKey(editing: tab) == key else { return }
                self.addressIndexCache = (key, index)
            }
        }
    }

    private var openTabsForSuggestions: [AddressSuggester.OpenTab] {
        document.nodes.map { AddressSuggester.OpenTab(id: $0.id, url: $0.url, title: $0.title) }
    }

    /// Good enough for one editing session: titles of other tabs changing meanwhile don't matter.
    func addressIndexKey(editing tab: UUID?) -> AddressIndexKey {
        AddressIndexKey(history: historyVersion, tabs: document.nodes.count, editing: tab, keepHistory: config.browser.keepHistory)
    }
}

extension JSONEncoder {
    static var history: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var history: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

struct AddressIndexKey: Equatable {
    var history: Int
    var tabs: Int
    var editing: UUID?
    var keepHistory: Bool
}
