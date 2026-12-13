import Foundation

/// The visible text of each tab's page, so Find Tab can find tabs by what is on them, including
/// tabs that are asleep or haven't loaded since launch. Kept on disk next to the canvas.
public struct PageTextIndex: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var url: String
        public var text: String

        public init(url: String, text: String) {
            self.url = url
            self.text = text
        }
    }

    public private(set) var entries: [UUID: Entry] = [:]
    /// Case- and diacritic-folded copies of the texts as UTF-8, for fast matching.
    private var folded: [UUID: [UInt8]] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public func text(of id: UUID) -> String? { entries[id]?.text }

    /// Stores a page's text (whitespace collapsed, cut at `limit` characters). Returns whether anything changed.
    @discardableResult
    public mutating func set(_ id: UUID, url: String, text raw: String, limit: Int) -> Bool {
        let text = Self.normalize(raw, limit: limit)
        guard !text.isEmpty else { return remove(id) }
        let entry = Entry(url: url, text: text)
        guard entries[id] != entry else { return false }
        entries[id] = entry
        folded[id] = Array(Self.fold(text).utf8)
        return true
    }

    @discardableResult
    public mutating func remove(_ id: UUID) -> Bool {
        folded[id] = nil
        return entries.removeValue(forKey: id) != nil
    }

    /// Adds the entries of `other` that this index doesn't have (newer text here wins).
    public mutating func merge(_ other: PageTextIndex) {
        for (id, entry) in other.entries where entries[id] == nil {
            entries[id] = entry
            folded[id] = other.folded[id] ?? Array(Self.fold(entry.text).utf8)
        }
    }

    /// Drops the text of tabs that no longer exist. Returns whether anything was removed.
    @discardableResult
    public mutating func prune(keeping ids: Set<UUID>) -> Bool {
        let gone = entries.keys.filter { !ids.contains($0) }
        for id in gone { remove(id) }
        return !gone.isEmpty
    }

    /// Whether the page contains every one of the (folded) terms.
    public func contains(_ id: UUID, allOf terms: [String]) -> Bool {
        guard let text = folded[id] else { return false }
        return terms.allSatisfy { Self.bytes(text, contain: Array($0.utf8)) }
    }

    /// Byte search: both sides are folded and precomposed, so equal text means equal bytes.
    static func bytes(_ haystack: [UInt8], contain needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        return haystack.withUnsafeBufferPointer { h in
            needle.withUnsafeBufferPointer { n in memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil }
        }
    }

    /// A short excerpt around the first occurrence of `term`, with the match's character range in it.
    public func snippet(for id: UUID, term: String, radius: Int = 70) -> TabSearch.Snippet? {
        guard let text = entries[id]?.text, !term.isEmpty,
              let match = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        // Start and end on word boundaries where possible.
        var start = text.index(match.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        if start > text.startIndex, let space = text[start ..< match.lowerBound].firstIndex(of: " ") {
            start = text.index(after: space)
        }
        var end = text.index(match.upperBound, offsetBy: radius * 2, limitedBy: text.endIndex) ?? text.endIndex
        if end < text.endIndex, let space = text[match.upperBound ..< end].lastIndex(of: " ") { end = space }
        let prefix = start > text.startIndex ? "…" : ""
        let suffix = end < text.endIndex ? "…" : ""
        let lower = prefix.count + text.distance(from: start, to: match.lowerBound)
        let length = text.distance(from: match.lowerBound, to: match.upperBound)
        return TabSearch.Snippet(text: prefix + text[start ..< end] + suffix, match: lower ..< lower + length)
    }

    // MARK: Text handling

    /// Lowercased, without accents or width differences, precomposed.
    public static func fold(_ string: String) -> String {
        // Plain ASCII (most addresses and many titles) only needs lowercasing.
        if string.utf8.allSatisfy({ $0 < 0x80 }) { return string.lowercased() }
        return string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    /// Collapses runs of whitespace (newlines included) into single spaces and cuts at `limit` characters.
    public static func normalize(_ raw: String, limit: Int) -> String {
        var result = ""
        result.reserveCapacity(min(raw.utf8.count, limit))
        var count = 0
        var pendingSpace = false
        for character in raw {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace {
                guard count + 1 < limit else { break }
                result.append(" ")
                count += 1
                pendingSpace = false
            }
            guard count < limit else { break }
            result.append(character)
            count += 1
        }
        return result
    }
}

extension PageTextIndex: Codable {
    private enum CodingKeys: String, CodingKey { case version, entries }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decodeIfPresent([String: Entry].self, forKey: .entries) ?? [:]
        for (key, entry) in raw {
            guard let id = UUID(uuidString: key) else { continue }
            entries[id] = entry
            folded[id] = Array(Self.fold(entry.text).utf8)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .version)
        try container.encode(Dictionary(uniqueKeysWithValues: entries.map { ($0.key.uuidString, $0.value) }), forKey: .entries)
    }
}

/// Finding tabs by title, address, label, group name and page text.
public enum TabSearch {
    public struct Candidate: Sendable {
        public var id: UUID
        /// Title, address, label and group names, in one string.
        public var metadata: String

        public init(id: UUID, metadata: String) {
            self.id = id
            self.metadata = metadata
        }
    }

    public struct Snippet: Equatable, Sendable {
        public var text: String
        /// Character offsets of the match within `text`.
        public var match: Range<Int>

        public init(text: String, match: Range<Int>) {
            self.text = text
            self.match = match
        }
    }

    public struct Match: Equatable, Sendable {
        public var id: UUID
        /// Set when the tab was found by its page text: where the words appear.
        public var snippet: Snippet?
        /// The query words that only appear in the page (not in the title or address).
        public var pageTerms: [String]

        public init(id: UUID, snippet: Snippet? = nil, pageTerms: [String] = []) {
            self.id = id
            self.snippet = snippet
            self.pageTerms = pageTerms
        }
    }

    /// The query split into folded words.
    public static func terms(_ query: String) -> [String] {
        PageTextIndex.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Tabs whose title, address, label or groups contain every word come first, in the given
    /// order; then tabs that need their page text to match, with a snippet. `snippets` limits how
    /// many snippets are made (they are the expensive part).
    public static func search(_ candidates: [Candidate], query: String, pageText: PageTextIndex?, snippets: Int = 20) -> [Match] {
        let words = terms(query)
        guard !words.isEmpty else { return candidates.map { Match(id: $0.id) } }
        var byMetadata: [Match] = []
        var byText: [Match] = []
        let needles = words.map { Array($0.utf8) }
        for candidate in candidates {
            let metadata = Array(PageTextIndex.fold(candidate.metadata).utf8)
            let missing = zip(words, needles).filter { !PageTextIndex.bytes(metadata, contain: $0.1) }.map(\.0)
            if missing.isEmpty {
                byMetadata.append(Match(id: candidate.id))
            } else if let pageText, pageText.contains(candidate.id, allOf: missing) {
                byText.append(Match(id: candidate.id, pageTerms: missing))
            }
        }
        for i in byText.indices.prefix(snippets) {
            // The longest page-only word is usually the most telling one to show.
            let term = byText[i].pageTerms.max { $0.count < $1.count } ?? ""
            byText[i].snippet = pageText?.snippet(for: byText[i].id, term: term)
        }
        return byMetadata + byText
    }
}
