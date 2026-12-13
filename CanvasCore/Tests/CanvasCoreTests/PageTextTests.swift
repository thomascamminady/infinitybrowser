import Foundation
import Testing
@testable import CanvasCore

@Suite struct PageTextTests {
    @Test func textIsCollapsedAndCut() {
        #expect(PageTextIndex.normalize("  Hello\n\n  world\t again ", limit: 100) == "Hello world again")
        #expect(PageTextIndex.normalize("abc def ghi", limit: 6) == "abc de")
        #expect(PageTextIndex.normalize(" \n ", limit: 10).isEmpty)
    }

    @Test func settingTheSameTextChangesNothing() {
        var index = PageTextIndex()
        let id = UUID()
        let added = index.set(id, url: "https://a.example", text: "Some text", limit: 100)
        let same = index.set(id, url: "https://a.example", text: "Some   text", limit: 100)
        let emptied = index.set(id, url: "https://a.example", text: "", limit: 100)
        #expect(added && !same)
        #expect(emptied, "empty text removes the entry")
        #expect(index.isEmpty)
    }

    @Test func titleMatchesComeFirstThenPageTextWithASnippet() throws {
        let title = UUID(), page = UUID(), neither = UUID()
        var index = PageTextIndex()
        index.set(page, url: "https://b.example", text: "Lots of words before. The Café Lemniscate opens at nine. More after.", limit: 1000)
        index.set(neither, url: "https://c.example", text: "Nothing to see here.", limit: 1000)
        let candidates = [
            TabSearch.Candidate(id: page, metadata: "Opening hours https://b.example"),
            TabSearch.Candidate(id: neither, metadata: "Other https://c.example"),
            TabSearch.Candidate(id: title, metadata: "Lemniscate - Wikipedia https://en.wikipedia.org"),
        ]
        let results = TabSearch.search(candidates, query: "lemniscate", pageText: index)
        #expect(results.map(\.id) == [title, page])
        #expect(results[0].snippet == nil)
        let snippet = try #require(results[1].snippet)
        let characters = Array(snippet.text)
        #expect(String(characters[snippet.match]) == "Lemniscate")
        #expect(results[1].pageTerms == ["lemniscate"])

        // Case and accents don't matter; every word has to be somewhere.
        #expect(TabSearch.search(candidates, query: "CAFE lemniscate", pageText: index).map(\.id) == [page])
        #expect(TabSearch.search(candidates, query: "opening nine", pageText: index).first?.pageTerms == ["nine"])
        #expect(TabSearch.search(candidates, query: "lemniscate zebra", pageText: index).isEmpty)
        #expect(TabSearch.search(candidates, query: "lemniscate", pageText: nil).map(\.id) == [title])
        #expect(TabSearch.search(candidates, query: "  ", pageText: index).count == 3)
    }

    @Test func longPagesGetEllipsizedSnippets() throws {
        var index = PageTextIndex()
        let id = UUID()
        let filler = Array(repeating: "filler", count: 200).joined(separator: " ")
        index.set(id, url: "", text: filler + " needle " + filler, limit: 100_000)
        let snippet = try #require(index.snippet(for: id, term: "needle"))
        #expect(snippet.text.hasPrefix("…") && snippet.text.hasSuffix("…"))
        #expect(snippet.text.count < 260)
        #expect(String(Array(snippet.text)[snippet.match]) == "needle")
    }

    @Test func savedIndexComesBackAndPrunes() throws {
        var index = PageTextIndex()
        let keep = UUID(), drop = UUID()
        index.set(keep, url: "https://a.example", text: "Résumé of the meeting", limit: 1000)
        index.set(drop, url: "https://b.example", text: "Old page", limit: 1000)
        var loaded = try JSONDecoder().decode(PageTextIndex.self, from: JSONEncoder().encode(index))
        #expect(loaded == index)
        #expect(loaded.contains(keep, allOf: ["resume"]))
        let pruned = loaded.prune(keeping: [keep])
        #expect(pruned)
        #expect(loaded.text(of: drop) == nil && loaded.text(of: keep) != nil)

        var fresh = PageTextIndex()
        fresh.set(keep, url: "https://a.example", text: "Newer text", limit: 1000)
        fresh.merge(index)
        #expect(fresh.text(of: keep) == "Newer text", "what is already here wins")
        #expect(fresh.text(of: drop) == "Old page")
    }

    @Test func findKeysMayOnlyShareWithGrouping() {
        #expect(ConfigLoader.load("{}").issues.isEmpty, "⌘G finds while the find bar is open, groups otherwise")
        let clash = ConfigLoader.load(#"{ "keyboard": { "menu": { "findNext": "cmd+t" } } }"#)
        #expect(clash.issues.contains { $0.message.contains("findNext, newTab") })
        let both = ConfigLoader.load(#"{ "keyboard": { "menu": { "findPrevious": "cmd+g" } } }"#)
        #expect(both.issues.contains { $0.message.contains("findNext, findPrevious, group") })
    }

    @Test func searchingFiveHundredPagesIsQuick() {
        var index = PageTextIndex()
        var candidates: [TabSearch.Candidate] = []
        let words = ["tree", "graph", "canvas", "browser", "node", "edge", "minimap", "focus", "group", "layout"]
        for i in 0 ..< 500 {
            let id = UUID()
            let text = (0 ..< 3000).map { words[($0 * 7 + i) % words.count] }.joined(separator: " ")
            index.set(id, url: "https://\(i).example", text: text + (i == 250 ? " lemniscate" : ""), limit: 20000)
            candidates.append(TabSearch.Candidate(id: id, metadata: "Page \(i) https://\(i).example"))
        }
        var results: [TabSearch.Match] = []
        let ms = medianMilliseconds(iterations: 5) { results = TabSearch.search(candidates, query: "lemniscate tree", pageText: index) }
        #expect(results.count == 1)
        #expect(ms < 60, "\(ms) ms")
    }
}
