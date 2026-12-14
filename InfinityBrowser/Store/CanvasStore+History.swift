import AppKit
import CanvasCore

/// Browsing history, for address bar suggestions. Every window shares one `SharedHistory`.
extension CanvasStore {
    var history: BrowsingHistory { sharedHistory.entries }
    var historyVersion: Int { sharedHistory.version }
    var historyURL: URL { sharedHistory.url }

    /// A page finished loading in a tab (`countVisit`), or its title changed later.
    func recordVisit(url: String, title: String, countVisit: Bool = true) {
        sharedHistory.record(url: url, title: title, countVisit: countVisit)
    }

    func saveHistory(synchronously: Bool) { sharedHistory.save(synchronously: synchronously) }

    func forgetHistory() {
        sharedHistory.forget()
        addressIndexCache = nil
    }

    /// History ▸ Clear: forgets visited pages and page text after asking.
    func confirmClearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear browsing history?"
        alert.informativeText = "Forgets the pages you visited and the page text kept for Search Tabs, in every window. Your tabs and canvases stay as they are."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        clearHistory()
    }

    func clearHistory() {
        forgetHistory()
        if let browser { browser.forEachStore { $0.forgetPageText() } } else { forgetPageText() }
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
