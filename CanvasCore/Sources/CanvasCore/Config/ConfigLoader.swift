import Foundation

/// A problem found while loading the config file. Loading never fails hard: the app keeps the
/// last good config (or the defaults) and shows these messages.
public struct ConfigIssue: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: Sendable { case error, warning }
    public var severity: Severity
    public var message: String

    public init(severity: Severity, message: String) {
        self.severity = severity
        self.message = message
    }

    public var description: String { (severity == .error ? "error: " : "warning: ") + message }
}

public struct ConfigLoadResult: Sendable {
    public var config: AppConfig
    public var issues: [ConfigIssue]
    public var hasErrors: Bool { issues.contains { $0.severity == .error } }
}

/// Reads JSON-with-comments config text, layers it over the defaults and validates it.
public enum ConfigLoader {
    /// Loads `text`. Keys that are missing keep their defaults; unknown keys produce warnings.
    public static func load(_ text: String, fallback: AppConfig = .default) -> ConfigLoadResult {
        var issues: [ConfigIssue] = []
        let stripped = JSONC.strip(text)
        // An empty file means "no overrides".
        guard !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ConfigLoadResult(config: .default, issues: [])
        }

        let userObject: Any
        do {
            userObject = try JSONSerialization.jsonObject(with: Data(stripped.utf8), options: [.fragmentsAllowed])
        } catch {
            return ConfigLoadResult(config: fallback, issues: [ConfigIssue(severity: .error,
                                                                       message: "invalid JSON: \(describe(error, in: stripped))")])
        }
        guard let user = userObject as? [String: Any] else {
            return ConfigLoadResult(config: fallback, issues: [ConfigIssue(severity: .error, message: "the config must be a JSON object { … }")])
        }

        // Values are always merged over the defaults, so deleting a key restores its default.
        let defaults = (try? jsonObject(of: AppConfig.default)) ?? [:]
        collectUnknownKeys(user, reference: defaults, path: "", into: &issues)
        let merged = deepMerge(defaults, user)

        do {
            let data = try JSONSerialization.data(withJSONObject: merged)
            let config = try JSONDecoder().decode(AppConfig.self, from: data)
            let (validated, warnings) = config.validated()
            return ConfigLoadResult(config: validated, issues: issues + warnings)
        } catch let DecodingError.dataCorrupted(context) {
            issues.append(ConfigIssue(severity: .error, message: "\(path(context.codingPath)): \(context.debugDescription)"))
        } catch let DecodingError.typeMismatch(type, context) {
            issues.append(ConfigIssue(severity: .error, message: "\(path(context.codingPath)): expected \(friendly(type))"))
        } catch let DecodingError.valueNotFound(type, context) {
            issues.append(ConfigIssue(severity: .error, message: "\(path(context.codingPath)): expected \(friendly(type)), found null"))
        } catch {
            issues.append(ConfigIssue(severity: .error, message: "\(error)"))
        }
        return ConfigLoadResult(config: fallback, issues: issues)
    }

    /// The config encoded as a JSON object tree.
    public static func jsonObject(of config: AppConfig) throws -> [String: Any] {
        let data = try JSONEncoder().encode(config)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    /// Recursively overlays `override` on `base`. Objects merge key by key; everything else is replaced.
    public static func deepMerge(_ base: [String: Any], _ override: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in override {
            if let nested = value as? [String: Any], let baseNested = base[key] as? [String: Any] {
                result[key] = deepMerge(baseNested, nested)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private static func collectUnknownKeys(_ object: [String: Any], reference: [String: Any], path: String, into issues: inout [ConfigIssue]) {
        for (key, value) in object {
            let keyPath = path.isEmpty ? key : "\(path).\(key)"
            guard let referenceValue = reference[key] else {
                let suggestion = closest(key, in: Array(reference.keys)).map { " — did you mean \"\($0)\"?" } ?? ""
                issues.append(ConfigIssue(severity: .warning, message: "unknown setting \"\(keyPath)\"\(suggestion)"))
                continue
            }
            if let nested = value as? [String: Any], let nestedReference = referenceValue as? [String: Any] {
                collectUnknownKeys(nested, reference: nestedReference, path: keyPath, into: &issues)
            }
        }
    }

    static func closest(_ key: String, in candidates: [String]) -> String? {
        let scored = candidates.map { ($0, levenshtein(key.lowercased(), $0.lowercased())) }
        guard let best = scored.min(by: { $0.1 < $1.1 }), best.1 <= max(2, key.count / 3) else { return nil }
        return best.0
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0 ... b.count)
        for i in 1 ... a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1 ... b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    private static func path(_ codingPath: [CodingKey]) -> String {
        codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            .replacingOccurrences(of: ".[", with: "[")
    }

    private static func friendly(_ type: Any.Type) -> String {
        switch type {
        case is String.Type: "a string"
        case is Bool.Type: "true or false"
        case is Double.Type, is CGFloat.Type, is Int.Type: "a number"
        default: "\(type)"
        }
    }

    /// Turns "…around character 123." into a line/column position.
    private static func describe(_ error: Error, in text: String) -> String {
        let message = (error as NSError).userInfo["NSDebugDescription"] as? String ?? error.localizedDescription
        guard let range = message.range(of: #"character (\d+)"#, options: .regularExpression),
              let offset = Int(message[range].split(separator: " ").last ?? "") else { return message }
        let (line, column) = position(ofUTF16Offset: offset, in: text)
        return "\(message) (line \(line), column \(column))"
    }

    static func position(ofUTF16Offset offset: Int, in text: String) -> (line: Int, column: Int) {
        var line = 1, column = 1
        for unit in text.utf16.prefix(offset) {
            if unit == 10 { line += 1; column = 1 } else { column += 1 }
        }
        return (line, column)
    }
}

/// JSON with comments and trailing commas, as used by VS Code and Zed settings files.
public enum JSONC {
    /// Removes `//` and `/* */` comments and trailing commas, leaving string contents untouched.
    /// Comments are replaced by spaces/newlines so error positions still match the original text.
    public static func strip(_ text: String) -> String {
        var output: [Character] = []
        output.reserveCapacity(text.count)
        let chars = Array(text)
        var i = 0
        var inString = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                output.append(c)
                if c == "\\", i + 1 < chars.count {
                    output.append(chars[i + 1])
                    i += 2
                    continue
                }
                if c == "\"" { inString = false }
                i += 1
            } else if c == "\"" {
                inString = true
                output.append(c)
                i += 1
            } else if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count, chars[i] != "\n" { output.append(" "); i += 1 }
            } else if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                output.append(" "); output.append(" ")
                i += 2
                while i < chars.count, !(chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "/") {
                    output.append(chars[i] == "\n" ? "\n" : " ")
                    i += 1
                }
                if i < chars.count { output.append(" "); output.append(" "); i += 2 }
            } else {
                output.append(c)
                i += 1
            }
        }
        return removeTrailingCommas(String(output))
    }

    static func removeTrailingCommas(_ text: String) -> String {
        var chars = Array(text)
        var inString = false
        var i = 0
        var lastCommaIndex: Int?
        while i < chars.count {
            let c = chars[i]
            if inString {
                if c == "\\" { i += 2; continue }
                if c == "\"" { inString = false }
            } else {
                switch c {
                case "\"": inString = true; lastCommaIndex = nil
                case ",": lastCommaIndex = i
                case "}", "]":
                    if let comma = lastCommaIndex { chars[comma] = " " }
                    lastCommaIndex = nil
                case " ", "\n", "\t", "\r": break
                default: lastCommaIndex = nil
                }
            }
            i += 1
        }
        return String(chars)
    }
}
