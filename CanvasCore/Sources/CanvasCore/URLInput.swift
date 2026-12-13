import Foundation

/// Turns whatever the user typed into the address field into a URL: either the address itself or a web search.
public enum URLInput {
    public static let defaultSearchTemplate = "https://duckduckgo.com/?q=%s"

    public static func url(from input: String, searchTemplate: String = defaultSearchTemplate) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           ["http", "https", "file", "about", "data", "blob"].contains(scheme) {
            return url
        }

        if !text.contains(" "), looksLikeHost(text) {
            let lower = text.lowercased()
            let isLocal = lower.hasPrefix("localhost") || lower.hasPrefix("127.") || lower.hasPrefix("[::1]")
                || lower.hasPrefix("0.0.0.0") || lower.split(separator: ":").first.map { isIPv4(String($0)) } == true
                || lower.contains(".local") || lower.contains(".test")
            if let url = URL(string: (isLocal ? "http://" : "https://") + text), url.host() != nil {
                return url
            }
        }

        let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? text
        return URL(string: searchTemplate.replacingOccurrences(of: "%s", with: query))
    }

    static func looksLikeHost(_ text: String) -> Bool {
        let hostPart = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let host = hostPart.split(separator: ":").first.map(String.init)?.lowercased() ?? hostPart
        if host == "localhost" || isIPv4(host) || hostPart.hasPrefix("[") { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        guard let tld = labels.last, tld.count >= 2, tld.allSatisfy(\.isLetter) else { return false }
        return labels.allSatisfy { label in label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }
    }

    static func isIPv4(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }
}

extension CharacterSet {
    static let urlQueryValueAllowed: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&+=?#")
        return set
    }()
}
