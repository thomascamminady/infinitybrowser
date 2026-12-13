import Foundation
import Testing
@testable import CanvasCore

@Suite struct HistoryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func addressesAreShownWithoutSchemeOrWWW() {
        #expect(AddressText.display("https://www.Example.com/a/") == "Example.com/a")
        #expect(AddressText.key("https://www.Example.com/Path") == "example.com/Path")
        #expect(AddressText.key("about:blank") == nil)
        #expect(AddressText.typedQuery("HTTPS://www.Wik") == "wik")
        #expect(AddressText.hostCompletions("en.m.wikipedia.org") == ["en.m.wikipedia.org", "m.wikipedia.org", "wikipedia.org"])
        #expect(AddressText.hostCompletions("localhost") == ["localhost"])
    }

    @Test func visitsAreCountedOncePerMinute() {
        var history = BrowsingHistory()
        history.record(url: "https://a.example/x", title: "", at: now)
        history.record(url: "https://a.example/x", title: "", at: now.addingTimeInterval(10))
        history.record(url: "https://a.example/x", title: "Page X", at: now.addingTimeInterval(20), countVisit: false)
        history.record(url: "https://a.example/x", title: "", at: now.addingTimeInterval(120))
        let entry = history.entries["a.example/x"]
        #expect(entry?.visits == 2)
        #expect(entry?.title == "Page X")
        #expect(entry?.lastVisit == now.addingTimeInterval(120))
        let untouched = history.record(url: "https://b.example", title: "B", at: now, countVisit: false)
        #expect(!untouched, "a title update alone doesn't add a page")
        let ignored = history.record(url: "file:///tmp/x.html", title: "", at: now)
        #expect(!ignored)
    }

    @Test func overTheLimitTheLeastVisitedGo() {
        var history = BrowsingHistory()
        for i in 0 ..< 10 {
            for visit in 0 ... i { history.record(url: "https://\(i).example", title: "", at: now.addingTimeInterval(Double(visit) * 100)) }
        }
        history.record(url: "https://new.example", title: "", at: now.addingTimeInterval(2000), limit: 10)
        #expect(history.count == 9)
        #expect(history.entries["9.example"] != nil)
        #expect(history.entries["0.example"] == nil)
    }

    @Test func historyComesBackFromDisk() throws {
        var history = BrowsingHistory()
        history.record(url: "https://a.example", title: "A", at: now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(BrowsingHistory.self, from: encoder.encode(history)) == history)
    }

    private func sampleHistory() -> BrowsingHistory {
        var history = BrowsingHistory()
        for _ in 0 ..< 3 { history.record(url: "https://en.wikipedia.org/wiki/Tree_(graph_theory)", title: "Tree (graph theory) - Wikipedia", at: now.addingTimeInterval(-3600)) }
        history.record(url: "https://en.wikipedia.org/wiki/Lemniscate", title: "Lemniscate - Wikipedia", at: now.addingTimeInterval(-86400 * 3))
        history.record(url: "https://www.wikihow.com/Plant-a-Tree", title: "How to Plant a Tree", at: now.addingTimeInterval(-86400 * 40))
        history.record(url: "https://news.ycombinator.com/", title: "Hacker News", at: now)
        return history
    }

    @Test func typingCompletesToTheMostVisitedHost() {
        let history = sampleHistory()
        func complete(_ typed: String) -> String? { AddressSuggester.suggest(typed, openTabs: [], history: history, now: now).completion }
        #expect(complete("wik") == "wikipedia.org")
        #expect(complete("Wik") == "Wikipedia.org", "what was typed is kept as typed")
        #expect(complete("en.w") == "en.wikipedia.org")
        #expect(complete("https://news") == "https://news.ycombinator.com")
        #expect(complete("en.wikipedia.org/wiki/L") == "en.wikipedia.org/wiki/Lemniscate")
        #expect(complete("wikipedia.org") == nil, "nothing left to add")
        #expect(complete("tree graph") == nil, "searches aren't completed")
        #expect(complete("zzz") == nil)
    }

    @Test func openTabsComeFirstAndTheEditedTabIsLeftOut() throws {
        let history = sampleHistory()
        let open = UUID(), editing = UUID()
        let tabs = [
            AddressSuggester.OpenTab(id: open, url: "https://en.wikipedia.org/wiki/Lemniscate", title: "Lemniscate - Wikipedia"),
            AddressSuggester.OpenTab(id: editing, url: "https://news.ycombinator.com/", title: "Hacker News"),
        ]
        let result = AddressSuggester.suggest("wiki", openTabs: tabs, history: history, excluding: editing, now: now)
        let first = try #require(result.suggestions.first)
        #expect(first.kind == .openTab(open), "an open tab beats history for the same match")
        #expect(result.suggestions.filter { $0.url.contains("Lemniscate") }.count == 1, "no duplicates")
        let news = AddressSuggester.suggest("news", openTabs: tabs, history: history, excluding: editing, now: now)
        #expect(news.suggestions.first?.kind == .history, "the tab being edited isn't offered as a tab to switch to")
    }

    @Test func wordsMatchTitlesWhenTheAddressDoesNot() {
        let result = AddressSuggester.suggest("plant tree", openTabs: [], history: sampleHistory(), now: now)
        #expect(result.suggestions.map(\.title) == ["How to Plant a Tree"])
        let graph = AddressSuggester.suggest("graph", openTabs: [], history: sampleHistory(), now: now)
        #expect(graph.suggestions.first?.title == "Tree (graph theory) - Wikipedia")
        #expect(AddressSuggester.suggest("   ", openTabs: [], history: sampleHistory(), now: now) == AddressSuggester.Result())
    }

    @Test func suggestingFromFiveThousandPagesIsQuick() {
        var history = BrowsingHistory()
        for i in 0 ..< 5000 {
            history.record(url: "https://site\(i % 400).example/articles/\(i)", title: "Article number \(i) about trees and graphs",
                           at: now.addingTimeInterval(Double(-i) * 60), limit: 10000)
        }
        let tabs = (0 ..< 300).map { AddressSuggester.OpenTab(id: UUID(), url: "https://tab\($0).example", title: "Tab \($0)") }
        // The index is built once per edit (in the background); each keystroke queries it.
        var index = AddressIndex(openTabs: tabs, history: history, now: now)
        let build = medianMilliseconds(iterations: 3) { index = AddressIndex(openTabs: tabs, history: history, now: now) }
        var result = AddressSuggester.Result()
        let words = medianMilliseconds(iterations: 5) { result = index.suggest("article graphs") }
        #expect(result.suggestions.count == 8)
        let prefix = medianMilliseconds(iterations: 5) { result = index.suggest("site12") }
        #expect(result.completion != nil)
        // Debug-build limits (release: ~1 ms, ~9 ms, ~30 ms).
        #expect(prefix < 60 && words < 200 && build < 1000, "prefix \(prefix) ms, words \(words) ms, build \(build) ms")
    }
}
