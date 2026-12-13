import Foundation

/// Address text helpers shared by history and suggestions.
public enum AddressText {
    /// What people type and read: no scheme, no "www.", no trailing slash.
    /// "https://www.example.com/a/" → "example.com/a".
    public static func display(_ url: String) -> String {
        var text = Substring(url)
        for prefix in ["https://", "http://"] where hasPrefixIgnoringCase(text, prefix) {
            text = text.dropFirst(prefix.count)
        }
        if hasPrefixIgnoringCase(text, "www.") { text = text.dropFirst(4) }
        if text.hasSuffix("/") { text = text.dropLast() }
        return String(text)
    }

    /// ASCII case-insensitive prefix check without allocating.
    static func hasPrefixIgnoringCase(_ text: Substring, _ prefix: String) -> Bool {
        var a = text.utf8.makeIterator()
        for b in prefix.utf8 {
            guard let c = a.next(), c | 0x20 == b | 0x20 else { return false }
        }
        return true
    }

    /// What was typed, ready to compare with `display` forms: lowercased, without scheme or "www.".
    public static func typedQuery(_ input: String) -> String {
        var text = Substring(input.lowercased())
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text = text.dropFirst(prefix.count) }
        if text.hasPrefix("www.") { text = text.dropFirst(4) }
        return String(text)
    }

    /// Identity of a web page for history: its display form, lowercased host. Nil for anything that
    /// isn't an http(s) page.
    public static func key(_ url: String) -> String? {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parsed.host(), !host.isEmpty else { return nil }
        let shown = display(url)
        guard let slash = shown.firstIndex(of: "/") else { return shown.lowercased() }
        return shown[..<slash].lowercased() + shown[slash...]
    }

    /// The host without "www.", lowercased.
    public static func host(_ url: String) -> String? {
        guard let host = URL(string: url)?.host()?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// "en.m.wikipedia.org" → ["en.m.wikipedia.org", "m.wikipedia.org", "wikipedia.org"]: what typing
    /// can complete to. Never a bare top-level domain.
    public static func hostCompletions(_ host: String) -> [String] {
        let labels = host.split(separator: ".")
        guard labels.count >= 2 else { return [host] }
        return (0 ... labels.count - 2).map { labels[$0...].joined(separator: ".") }
    }
}

/// Pages visited, for address bar suggestions. Kept on this Mac only, next to the canvas.
public struct BrowsingHistory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var url: String
        public var title: String
        public var visits: Int
        public var lastVisit: Date

        public init(url: String, title: String, visits: Int, lastVisit: Date) {
            self.url = url
            self.title = title
            self.visits = visits
            self.lastVisit = lastVisit
        }
    }

    /// Keyed by `AddressText.key`.
    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    /// Records a visit, or with `countVisit: false` only updates the title. Loading the same page
    /// again within a minute (reloads, redirects) counts once. Returns whether anything changed.
    @discardableResult
    public mutating func record(url: String, title: String, at date: Date = Date(), countVisit: Bool = true, limit: Int = 5000) -> Bool {
        guard let key = AddressText.key(url) else { return false }
        if var entry = entries[key] {
            let before = entry
            if countVisit, date.timeIntervalSince(entry.lastVisit) > 60 { entry.visits += 1 }
            if countVisit { entry.lastVisit = max(entry.lastVisit, date) }
            if !title.isEmpty { entry.title = title }
            entry.url = url
            entries[key] = entry
            return entry != before
        }
        guard countVisit else { return false }
        entries[key] = Entry(url: url, title: title, visits: 1, lastVisit: date)
        if entries.count > limit { trim(to: max(1, limit * 9 / 10), now: date) }
        return true
    }

    public mutating func remove(url: String) {
        if let key = AddressText.key(url) { entries[key] = nil }
    }

    /// Keeps the `count` entries with the highest frecency.
    mutating func trim(to count: Int, now: Date) {
        guard entries.count > count else { return }
        let ranked = entries.sorted { Self.frecency($0.value, now: now) > Self.frecency($1.value, now: now) }
        entries = Dictionary(uniqueKeysWithValues: ranked.prefix(count).map { ($0.key, $0.value) })
    }

    /// Visits, weighted by how long ago the last one was.
    public static func frecency(_ entry: Entry, now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(entry.lastVisit) / 86400)
        let recency = days < 1 ? 1.0 : days < 7 ? 0.7 : days < 30 ? 0.5 : days < 90 ? 0.3 : 0.1
        return Double(entry.visits) * recency
    }
}

/// One row under the address field.
public struct AddressSuggestion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// An open tab: choosing it goes to that tab instead of loading the page again.
        case openTab(UUID)
        case history
    }

    public var kind: Kind
    public var url: String
    public var title: String

    public init(kind: Kind, url: String, title: String) {
        self.kind = kind
        self.url = url
        self.title = title
    }
}

/// Ranks open tabs and history for what is being typed into an address field, and picks what to
/// complete the typing to.
public enum AddressSuggester {
    public struct OpenTab: Sendable {
        public var id: UUID
        public var url: String
        public var title: String

        public init(id: UUID, url: String, title: String) {
            self.id = id
            self.url = url
            self.title = title
        }
    }

    public struct Result: Equatable, Sendable {
        public var suggestions: [AddressSuggestion]
        /// What to complete the typed text to (it starts with exactly what was typed), if anything.
        public var completion: String?

        public init(suggestions: [AddressSuggestion] = [], completion: String? = nil) {
            self.suggestions = suggestions
            self.completion = completion
        }
    }

    /// An open tab counts like this many recent visits, so it ranks near the top.
    static let openTabWeight = 3.0

    /// One-off suggestions; for typing, build an `AddressIndex` once and query it per keystroke.
    public static func suggest(_ typed: String, openTabs: [OpenTab], history: BrowsingHistory, excluding current: UUID? = nil,
                               now: Date = Date(), limit: Int = 8) -> Result {
        AddressIndex(openTabs: openTabs, history: history, excluding: current, now: now).suggest(typed, limit: limit)
    }
}

/// Open tabs and history prepared for matching: everything that is slow (folding, splitting
/// addresses) is done once, so each keystroke is a quick scan of bytes.
public struct AddressIndex: Sendable {
    struct Item: Sendable {
        var kind: AddressSuggestion.Kind
        var url: String
        var title: String
        var weight: Double
        /// `AddressText.display`, as is (for completing paths) and lowercased as bytes (for matching).
        var display: String
        var shown: [UInt8]
        /// What typing without a "/" can complete to, lowercased: "en.wikipedia.org", "wikipedia.org".
        var hosts: [String]
        var hostBytes: [[UInt8]]
        /// Folded title and address, for word matches.
        var haystack: [UInt8]
        var titleWords: [Substring]
    }

    let items: [Item]

    public init(openTabs: [AddressSuggester.OpenTab], history: BrowsingHistory, excluding current: UUID? = nil, now: Date = Date()) {
        var byKey: [String: (kind: AddressSuggestion.Kind, url: String, title: String, weight: Double)] = [:]
        byKey.reserveCapacity(history.count + openTabs.count)
        for (key, entry) in history.entries {
            byKey[key] = (.history, entry.url, entry.title, BrowsingHistory.frecency(entry, now: now))
        }
        // An open tab wins over its own history entry.
        for tab in openTabs where tab.id != current {
            guard let key = AddressText.key(tab.url) else { continue }
            let known = byKey[key]
            byKey[key] = (.openTab(tab.id), tab.url, tab.title.isEmpty ? known?.title ?? "" : tab.title,
                          (known?.weight ?? 0) + AddressSuggester.openTabWeight)
        }
        items = byKey.values.map { value in
            let display = AddressText.display(value.url)
            let lower = display.lowercased()
            let host = lower.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            let hosts = Self.completions(of: String(host))
            let folded = PageTextIndex.fold(value.title)
            let shown = Array(lower.utf8)
            let foldedAddress = shown.allSatisfy { $0 < 0x80 } ? shown : Array(PageTextIndex.fold(lower).utf8)
            return Item(kind: value.kind, url: value.url, title: value.title, weight: value.weight, display: display,
                        shown: shown, hosts: hosts, hostBytes: hosts.map { Array($0.utf8) },
                        haystack: Array(folded.utf8) + [0x20] + foldedAddress,
                        titleWords: folded.split { !$0.isLetter && !$0.isNumber })
        }
    }

    /// Host completions, except for IP addresses (typing "0.1" shouldn't complete to "0.1:8080").
    static func completions(of host: String) -> [String] {
        let name = host.prefix { $0 != ":" }
        if name.split(separator: ".").last?.allSatisfy(\.isNumber) == true { return [host] }
        return AddressText.hostCompletions(host)
    }

    public func suggest(_ typed: String, limit: Int = 8) -> AddressSuggester.Result {
        let input = String(typed.drop { $0.isWhitespace })
        guard !input.isEmpty else { return AddressSuggester.Result() }
        let query = AddressText.typedQuery(input)
        let queryBytes = Array(query.utf8)
        let words = PageTextIndex.fold(input).split(whereSeparator: \.isWhitespace).map(String.init)
        let wordBytes = words.map { Array($0.utf8) }
        let completes = !query.isEmpty && !input.contains(where: \.isWhitespace)
        let byPath = query.contains("/")

        // The address (or a part of its host: "wik" for en.wikipedia.org) starting with what was
        // typed beats every word appearing in the title or address. Within each, most visited
        // first, so the list agrees with the inline completion.
        var scored: [(index: Int, score: Double)] = []
        var targets: [String: Double] = [:]
        for (i, item) in items.enumerated() {
            let prefix = !queryBytes.isEmpty && item.shown.starts(with: queryBytes)
            let hostPrefix = !prefix && !queryBytes.isEmpty && !byPath && item.hostBytes.contains { $0.starts(with: queryBytes) }
            if completes {
                if byPath {
                    if prefix { targets[item.display, default: 0] += item.weight }
                } else if prefix || hostPrefix {
                    for (host, bytes) in zip(item.hosts, item.hostBytes) where bytes.starts(with: queryBytes) {
                        targets[host, default: 0] += item.weight
                    }
                }
            }
            let strength: Double
            if prefix || hostPrefix {
                strength = 3
            } else if !wordBytes.isEmpty, wordBytes.allSatisfy({ PageTextIndex.bytes(item.haystack, contain: $0) }) {
                strength = words.allSatisfy { word in item.titleWords.contains { $0.hasPrefix(word) } } ? 1.5 : 1
            } else {
                continue
            }
            scored.append((i, strength * 100 + min(item.weight, 99)))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : items[$0.index].url.count < items[$1.index].url.count }
        let suggestions = scored.prefix(limit).map { items[$0.index] }.map { AddressSuggestion(kind: $0.kind, url: $0.url, title: $0.title) }

        // Typing without a "/" completes to a host ("wik" → "wikipedia.org"); with one, to a whole
        // address. The most visited wins; on a tie, the shorter.
        var completion: String?
        if let best = targets.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key.count > $1.key.count })?.key,
           best.count > query.count {
            completion = input + best.dropFirst(query.count)
        }
        return AddressSuggester.Result(suggestions: suggestions, completion: completion)
    }
}
