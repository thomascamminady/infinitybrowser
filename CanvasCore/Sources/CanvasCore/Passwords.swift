import CryptoKit
import Foundation

/// A user name and password saved for a website.
public struct SavedLogin: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// The host it was saved on, lowercased and without "www.".
    public var host: String
    public var username: String
    public var password: String
    public var created: Date
    public var modified: Date
    public var lastUsed: Date?
    /// What another password manager called it, from an import.
    public var title: String?
    public var notes: String?

    public init(id: UUID = UUID(), host: String, username: String, password: String, created: Date, modified: Date? = nil,
                lastUsed: Date? = nil, title: String? = nil, notes: String? = nil) {
        self.id = id
        self.host = LoginSite.normalize(host)
        self.username = username
        self.password = password
        self.created = created
        self.modified = modified ?? created
        self.lastUsed = lastUsed
        self.title = title
        self.notes = notes
    }
}

/// Which hosts share logins.
///
/// A login saved on `accounts.example.com` is offered on `example.com` and its other subdomains,
/// as in Safari, but never across a public suffix: `alice.github.io` and `bob.github.io` are
/// different sites. The list of suffixes covers the common country domains and hosting services
/// rather than the whole Public Suffix List, so unusual ones fall back to matching the exact host.
public enum LoginSite {
    /// "WWW.Example.com." → "example.com".
    public static func normalize(_ host: String) -> String {
        var host = host.lowercased().trimmingCharacters(in: .whitespaces)
        while host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www."), host.split(separator: ".").count > 2 { host.removeFirst(4) }
        return host
    }

    /// The host of an address, with or without a scheme. `nil` for anything that isn't a web page.
    public static func host(fromAddress address: String) -> String? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some exports keep several addresses in one cell; the first one is the login's.
        if let first = text.split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == " " }).first { text = String(first) }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = components.host, !host.isEmpty else { return nil }
        return normalize(host)
    }

    /// The registrable domain: "accounts.google.com" → "google.com", "news.bbc.co.uk" → "bbc.co.uk".
    public static func site(of host: String) -> String {
        let host = normalize(host)
        if isIPAddress(host) { return host }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        for length in [3, 2] where labels.count > length {
            let suffix = labels.suffix(length).joined(separator: ".")
            if publicSuffixes.contains(suffix) { return labels.suffix(length + 1).joined(separator: ".") }
        }
        return labels.suffix(2).joined(separator: ".")
    }

    public static func isIPAddress(_ host: String) -> Bool {
        host.contains(":") || host.split(separator: ".").allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    /// Pages served from this Mac, which may use plain http.
    public static func isLocal(_ host: String) -> Bool {
        let host = normalize(host)
        return host == "localhost" || host.hasSuffix(".localhost") || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    /// Whether passwords may be filled in or saved on a page with this origin: https, or http on this Mac.
    public static func isSecure(scheme: String, host: String) -> Bool {
        let scheme = scheme.lowercased()
        return scheme == "https" || (scheme == "http" && isLocal(host))
    }

    /// Suffixes under which each label is a different owner.
    static let publicSuffixes: Set<String> = [
        // Country domains with a second level.
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk", "net.uk", "sch.uk", "nhs.uk", "police.uk",
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "asn.au", "id.au",
        "co.nz", "org.nz", "net.nz", "ac.nz", "govt.nz", "school.nz",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp", "gr.jp", "ed.jp", "lg.jp",
        "co.kr", "or.kr", "ne.kr", "go.kr", "ac.kr", "re.kr",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn",
        "com.hk", "org.hk", "edu.hk", "gov.hk", "com.tw", "org.tw", "edu.tw", "gov.tw",
        "co.in", "net.in", "org.in", "firm.in", "gen.in", "ind.in", "ac.in", "edu.in", "gov.in", "res.in",
        "com.sg", "edu.sg", "gov.sg", "com.my", "com.ph", "com.pk", "com.vn", "co.th", "ac.th", "go.th", "in.th",
        "co.id", "or.id", "ac.id", "go.id", "co.il", "org.il", "ac.il", "gov.il",
        "com.tr", "org.tr", "edu.tr", "gov.tr", "com.sa", "com.eg", "com.ng", "co.ke", "co.za", "org.za", "gov.za", "ac.za",
        "com.br", "net.br", "org.br", "gov.br", "edu.br", "com.ar", "gob.ar", "com.mx", "org.mx", "gob.mx", "edu.mx",
        "com.co", "com.pe", "com.ve", "com.uy", "com.ec", "cl.cl",
        "com.ua", "com.pl", "net.pl", "org.pl", "com.es", "org.es", "gob.es", "co.at", "or.at", "ac.at", "gv.at",
        "com.pt", "com.gr", "com.cy", "com.mt", "co.hu", "com.ru", "org.ru",
        // Hosting services where every subdomain belongs to someone else.
        "github.io", "gitlab.io", "codeberg.page", "herokuapp.com", "netlify.app", "vercel.app", "pages.dev",
        "workers.dev", "web.app", "firebaseapp.com", "appspot.com", "blogspot.com", "wordpress.com", "tumblr.com",
        "azurewebsites.net", "cloudfront.net", "s3.amazonaws.com", "elasticbeanstalk.com", "onrender.com", "fly.dev",
        "glitch.me", "repl.co", "replit.app", "ngrok.io", "ngrok-free.app", "ngrok.app", "now.sh", "surge.sh",
        "neocities.org", "myshopify.com", "wixsite.com", "squarespace.com", "substack.com", "notion.site",
        "readthedocs.io", "duckdns.org", "dyndns.org", "no-ip.org", "deno.dev", "railway.app", "up.railway.app",
        "streamlit.app", "hf.space", "carrd.co", "webflow.io", "framer.website", "bubbleapps.io",
    ]
}

/// Every saved login, plus the sites you never want to save for.
public struct PasswordVault: Codable, Equatable, Sendable {
    public var logins: [SavedLogin] = []
    /// Hosts where you chose "Never for This Website".
    public var neverSave: Set<String> = []

    public init(logins: [SavedLogin] = [], neverSave: Set<String> = []) {
        self.logins = logins
        self.neverSave = neverSave
    }

    /// Logins to offer on a page: those saved on its exact host first, then the rest of the site;
    /// most recently used first within each.
    public func logins(for host: String) -> [SavedLogin] {
        let host = LoginSite.normalize(host)
        let site = LoginSite.site(of: host)
        func recency(_ login: SavedLogin) -> Date { login.lastUsed ?? login.modified }
        let exact = logins.filter { $0.host == host }.sorted { recency($0) > recency($1) }
        // A site that is an IP address or a lone host has nothing beyond the exact match.
        guard site != host || host.contains(".") else { return exact }
        let sameSite = logins.filter { $0.host != host && LoginSite.site(of: $0.host) == site }.sorted { recency($0) > recency($1) }
        return exact + sameSite
    }

    public enum SaveOffer: Equatable, Sendable {
        /// Already saved, or you said never for this site.
        case nothing
        case save
        /// The user name is saved here with another password.
        case update(UUID)
    }

    /// What to ask after you sign in on `host` with these details.
    public func offer(host: String, username: String, password: String) -> SaveOffer {
        let host = LoginSite.normalize(host)
        guard !password.isEmpty, !neverSave.contains(host) else { return .nothing }
        let here = logins.filter { $0.host == host }
        if let same = here.first(where: { $0.username == username }) {
            return same.password == password ? .nothing : .update(same.id)
        }
        // A password-only step of a sign-in you already saved.
        if username.isEmpty, here.contains(where: { $0.password == password }) { return .nothing }
        return .save
    }

    /// Saves a login, replacing the password if this user name is already saved on the host.
    @discardableResult
    public mutating func save(host: String, username: String, password: String, now: Date = Date()) -> SavedLogin {
        let host = LoginSite.normalize(host)
        neverSave.remove(host)
        if let i = logins.firstIndex(where: { $0.host == host && $0.username == username }) {
            logins[i].password = password
            logins[i].modified = now
            logins[i].lastUsed = now
            return logins[i]
        }
        let login = SavedLogin(host: host, username: username, password: password, created: now, lastUsed: now)
        logins.append(login)
        return login
    }

    /// Replaces a login edited in the Passwords window.
    public mutating func update(_ login: SavedLogin, now: Date = Date()) {
        guard let i = logins.firstIndex(where: { $0.id == login.id }) else { return }
        var login = login
        login.host = LoginSite.normalize(login.host)
        if login != logins[i] { login.modified = now }
        logins[i] = login
    }

    public mutating func remove(_ id: UUID) { logins.removeAll { $0.id == id } }

    public mutating func markUsed(_ id: UUID, now: Date = Date()) {
        if let i = logins.firstIndex(where: { $0.id == id }) { logins[i].lastUsed = now }
    }

    public mutating func neverSave(on host: String) { neverSave.insert(LoginSite.normalize(host)) }

    public struct ImportResult: Equatable, Sendable {
        public var added = 0
        /// Same host and user name, different password: the imported one wins.
        public var updated = 0
        public var unchanged = 0
        /// Rows without an address or a password.
        public var skipped = 0
        public init() {}
    }

    public mutating func importLogins(_ rows: [ImportedLogin], skipped: Int = 0, now: Date = Date()) -> ImportResult {
        var result = ImportResult()
        result.skipped = skipped
        for row in rows {
            guard let host = LoginSite.host(fromAddress: row.address), !row.password.isEmpty else {
                result.skipped += 1
                continue
            }
            if let i = logins.firstIndex(where: { $0.host == host && $0.username == row.username }) {
                if logins[i].password == row.password {
                    result.unchanged += 1
                } else {
                    logins[i].password = row.password
                    logins[i].modified = now
                    result.updated += 1
                }
                continue
            }
            logins.append(SavedLogin(host: host, username: row.username, password: row.password, created: now,
                                     title: row.title.isEmpty ? nil : row.title, notes: row.notes.isEmpty ? nil : row.notes))
            result.added += 1
        }
        return result
    }
}

/// One row of another password manager's export.
public struct ImportedLogin: Equatable, Sendable {
    public var address: String
    public var username: String
    public var password: String
    public var title: String
    public var notes: String

    public init(address: String, username: String, password: String, title: String = "", notes: String = "") {
        self.address = address
        self.username = username
        self.password = password
        self.title = title
        self.notes = notes
    }
}

/// Reads the CSV files that Apple Passwords, Safari, Chrome, Edge, Firefox, 1Password, Bitwarden and
/// LastPass export, and writes the one Apple Passwords imports.
public enum PasswordCSV {
    public enum Failure: Error, Equatable {
        case empty
        /// The first row doesn't name an address column and a password column.
        case unrecognizedColumns([String])
    }

    public static func parse(_ text: String) throws -> (logins: [ImportedLogin], skipped: Int) {
        let rows = self.rows(text).filter { !($0.count == 1 && $0[0].isEmpty) }
        guard let header = rows.first else { throw Failure.empty }
        let names = header.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func column(_ candidates: [String]) -> Int? {
            for candidate in candidates { if let i = names.firstIndex(of: candidate) { return i } }
            return nil
        }
        guard let address = column(["url", "login_uri", "website", "web site", "uri", "urls", "origin", "hostname", "login url", "address"]),
              let password = column(["password", "login_password"]) else {
            throw Failure.unrecognizedColumns(header)
        }
        let username = column(["username", "login_username", "user name", "login", "email", "user", "e-mail"])
        let title = column(["title", "name"])
        let notes = column(["notes", "note", "extra", "comments"])
        let type = column(["type"])

        var logins: [ImportedLogin] = []
        var skipped = 0
        for row in rows.dropFirst() {
            func value(_ i: Int?) -> String { i.flatMap { row.indices.contains($0) ? row[$0] : nil } ?? "" }
            // Bitwarden exports notes and cards in the same file.
            if let type, !value(type).isEmpty, value(type).lowercased() != "login" { skipped += 1; continue }
            let login = ImportedLogin(address: value(address), username: value(username), password: value(password),
                                      title: value(title), notes: value(notes))
            if login.password.isEmpty || LoginSite.host(fromAddress: login.address) == nil { skipped += 1; continue }
            logins.append(login)
        }
        return (logins, skipped)
    }

    /// RFC 4180: commas, quoted fields with "" for a quote, and line breaks inside quotes.
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = iterator.next()
        if pending == "\u{FEFF}" { pending = iterator.next() }
        while let c = pending {
            pending = iterator.next()
            if quoted {
                if c == "\"" {
                    if pending == "\"" { field.unicodeScalars.append("\""); pending = iterator.next() } else { quoted = false }
                } else {
                    field.unicodeScalars.append(c)
                }
                continue
            }
            switch c {
            case "\"": quoted = true
            case ",": row.append(field); field = ""
            case "\r":
                if pending == "\n" { pending = iterator.next() }
                row.append(field); rows.append(row); row = []; field = ""
            case "\n": row.append(field); rows.append(row); row = []; field = ""
            default: field.unicodeScalars.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// Apple Passwords' format (File ▸ Import Passwords in the Passwords app).
    public static func export(_ logins: [SavedLogin]) -> String {
        func cell(_ text: String) -> String {
            text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
                ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        var lines = ["Title,URL,Username,Password,Notes,OTPAuth"]
        for login in logins.sorted(by: { ($0.host, $0.username) < ($1.host, $1.username) }) {
            let title = login.title ?? "\(login.host) (\(login.username))"
            lines.append([title, "https://\(login.host)/", login.username, login.password, login.notes ?? "", ""].map(cell).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Passwords suggested for new accounts.
public enum StrongPassword {
    /// Lowercase letters and digits without look-alikes (no l, o, 0, 1).
    static let alphabet = Array("abcdefghijkmnpqrstuvwxyz23456789")

    /// Three groups of six, like Safari's: "kaxbe9-fycmyq-hejDod". One capital and at least one
    /// digit, about 85 bits of randomness, and easy to type on a phone.
    public static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        return make(using: &generator)
    }

    public static func make<R: RandomNumberGenerator>(using generator: inout R) -> String {
        while true {
            var characters = (0 ..< 18).map { _ in alphabet.randomElement(using: &generator)! }
            guard characters.contains(where: \.isNumber) else { continue }
            let letters = characters.indices.filter { characters[$0].isLetter }
            guard let capital = letters.randomElement(using: &generator) else { continue }
            characters[capital] = Character(characters[capital].uppercased())
            let text = String(characters)
            return [text.prefix(6), text.dropFirst(6).prefix(6), text.suffix(6)].joined(separator: "-")
        }
    }
}

/// The vault on disk: JSON sealed with AES-GCM. The key lives in the keychain.
public enum VaultSealing {
    static let magic = Data("IBPV1".utf8)

    public enum Failure: Error, Equatable {
        case notAVault
        /// The key doesn't open it (or the file was changed).
        case wrongKey
    }

    public static func seal(_ vault: PasswordVault, key: SymmetricKey) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let sealed = try AES.GCM.seal(encoder.encode(vault), using: key)
        guard let combined = sealed.combined else { throw Failure.notAVault }
        return magic + combined
    }

    public static func open(_ data: Data, key: SymmetricKey) throws -> PasswordVault {
        guard data.starts(with: magic) else { throw Failure.notAVault }
        let plain: Data
        do {
            plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data.dropFirst(magic.count)), using: key)
        } catch {
            throw Failure.wrongKey
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PasswordVault.self, from: plain)
    }
}
