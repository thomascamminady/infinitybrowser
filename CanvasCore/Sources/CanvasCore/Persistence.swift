import Foundation

/// Crash-safe storage for the canvas.
///
/// - Saves are atomic (write to a temporary file, then rename), so a crash mid-save never leaves a
///   half-written file.
/// - Snapshots go to `Backups/` at most every `backupInterval`; old ones are thinned out
///   (keep the newest `keepRecent`, plus the last one of each of the past `keepDaily` days).
/// - A file that can't be read is never overwritten: it is moved aside and the newest readable
///   backup is loaded instead.
public struct DocumentStorage: Sendable {
    public var directory: URL
    public var fileName: String
    public var backupInterval: TimeInterval
    public var keepRecent: Int
    public var keepDaily: Int

    public init(directory: URL, fileName: String = "canvas.json", backupInterval: TimeInterval = 300,
                keepRecent: Int = 12, keepDaily: Int = 14) {
        self.directory = directory
        self.fileName = fileName
        self.backupInterval = backupInterval
        self.keepRecent = keepRecent
        self.keepDaily = keepDaily
    }

    public var fileURL: URL { directory.appendingPathComponent(fileName) }
    public var backupDirectory: URL { directory.appendingPathComponent("Backups", isDirectory: true) }
    public var sessionDirectory: URL { directory.appendingPathComponent("Sessions", isDirectory: true) }

    public enum LoadResult: Sendable {
        /// Nothing has been saved yet.
        case fresh
        case loaded(CanvasDocument)
        /// The main file was missing or damaged; a backup was loaded. `damaged` is where the bad file was moved.
        case recovered(CanvasDocument, backup: URL, damaged: URL?)
        /// The main file was damaged and no backup could be read. The damaged file was moved to `damaged`.
        case unrecoverable(damaged: URL?)

        public var document: CanvasDocument? {
            switch self {
            case let .loaded(doc), let .recovered(doc, _, _): doc
            case .fresh, .unrecoverable: nil
            }
        }
    }

    public struct Backup: Sendable, Equatable {
        public var url: URL
        public var date: Date
    }

    // MARK: Encoding

    /// Dates are stored as Foundation's own number (seconds since 2001), which round-trips exactly.
    public static func encode(_ document: CanvasDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .deferredToDate
        return try encoder.encode(document.sanitized())
    }

    /// Accepts dates as numbers or ISO 8601 strings (with or without fractional seconds).
    public static func decode(_ data: Data) throws -> CanvasDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: seconds) }
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(text, strategy: .iso8601) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unreadable date \(text)")
        }
        return try decoder.decode(CanvasDocument.self, from: data).sanitized()
    }

    // MARK: Loading

    public func load(now: Date = Date()) -> LoadResult {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            if let data = try? Data(contentsOf: fileURL), let doc = try? Self.decode(data) {
                return .loaded(doc)
            }
            let damaged = moveAside(fileURL, now: now)
            if let (doc, backup) = newestReadableBackup() { return .recovered(doc, backup: backup, damaged: damaged) }
            return .unrecoverable(damaged: damaged)
        }
        // The main file is gone but backups exist: recover rather than start over.
        if let (doc, backup) = newestReadableBackup() { return .recovered(doc, backup: backup, damaged: nil) }
        return .fresh
    }

    private func newestReadableBackup() -> (CanvasDocument, URL)? {
        for backup in backups() {
            if let data = try? Data(contentsOf: backup.url), let doc = try? Self.decode(data) { return (doc, backup.url) }
        }
        return nil
    }

    private func moveAside(_ url: URL, now: Date) -> URL? {
        let target = directory.appendingPathComponent("canvas.damaged-\(Self.stamp(now)).json")
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }

    // MARK: Saving

    /// Atomically writes the document and takes a backup snapshot when one is due.
    /// Returns the backup written, if any.
    @discardableResult
    public func save(_ document: CanvasDocument, now: Date = Date()) throws -> URL? {
        let data = try Self.encode(document)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic])
        let last = backups().first?.date
        guard last == nil || now.timeIntervalSince(last!) >= backupInterval || now < last! else { return nil }
        return try writeBackup(data, now: now)
    }

    /// Writes a snapshot right away (before risky operations such as importing or clearing).
    @discardableResult
    public func backup(_ document: CanvasDocument, now: Date = Date()) throws -> URL {
        try writeBackup(Self.encode(document), now: now)
    }

    private func writeBackup(_ data: Data, now: Date) throws -> URL {
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        var url = backupDirectory.appendingPathComponent("canvas-\(Self.stamp(now)).json")
        var counter = 1
        while FileManager.default.fileExists(atPath: url.path) {
            counter += 1
            url = backupDirectory.appendingPathComponent("canvas-\(Self.stamp(now))-\(counter).json")
        }
        try data.write(to: url, options: [.atomic])
        pruneBackups(now: now)
        return url
    }

    /// Backups, newest first.
    public func backups() -> [Backup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { url -> Backup? in
            guard url.pathExtension == "json", let date = Self.date(fromBackupName: url.lastPathComponent) else { return nil }
            return Backup(url: url, date: date)
        }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
    }

    public func loadBackup(_ backup: Backup) throws -> CanvasDocument {
        try Self.decode(Data(contentsOf: backup.url))
    }

    public func pruneBackups(now: Date = Date()) {
        let all = backups()
        let keep = BackupRetention.keep(dates: all.map(\.date), now: now, recent: keepRecent, daily: keepDaily)
        for (i, backup) in all.enumerated() where !keep.contains(i) {
            try? FileManager.default.removeItem(at: backup.url)
        }
    }

    // MARK: Names

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func date(fromBackupName name: String) -> Date? {
        guard name.hasPrefix("canvas-"), name.count >= 22 else { return nil }
        let start = name.index(name.startIndex, offsetBy: 7)
        let end = name.index(start, offsetBy: 15)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.date(from: String(name[start ..< end]))
    }
}

/// Which backups to keep.
public enum BackupRetention {
    /// Indices into `dates` (newest first) to keep: the newest `recent`, plus the newest backup of
    /// each of the last `daily` calendar days.
    public static func keep(dates: [Date], now: Date, recent: Int, daily: Int,
                            calendar: Calendar = Calendar(identifier: .gregorian)) -> Set<Int> {
        var keep = Set(dates.indices.prefix(max(recent, 1)))
        guard daily > 0 else { return keep }
        var seenDays = Set<DateComponents>()
        let oldest = calendar.date(byAdding: .day, value: -daily, to: now) ?? now
        for (i, date) in dates.enumerated() where date >= oldest {
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            if seenDays.insert(day).inserted { keep.insert(i) }
        }
        return keep
    }
}

/// Per-tab browsing state (WebKit's back/forward list and scroll position), one small file per tab,
/// kept apart from the canvas so the canvas file stays small and fast to save.
public struct TabStateStore: Sendable {
    public var directory: URL

    public init(directory: URL) { self.directory = directory }

    func url(for id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).state") }

    public func write(_ data: Data, for id: UUID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(for: id), options: [.atomic])
    }

    public func read(_ id: UUID) -> Data? { try? Data(contentsOf: url(for: id)) }

    public func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(for: id)) }

    /// Deletes state for tabs that no longer exist (neither open nor in the closed-tabs history).
    public func prune(keeping ids: Set<UUID>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "state" {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), ids.contains(id) { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
