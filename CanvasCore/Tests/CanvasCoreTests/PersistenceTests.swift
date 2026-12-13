import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct DocumentFormatTests {
    func sample() -> CanvasDocument {
        var doc = CanvasDocument()
        let root = BrowserNode(frame: CGRect(x: 1, y: 2, width: 300, height: 400), url: "https://example.com", title: "Example",
                               color: "#123456", pageZoom: 1.25, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        doc.nodes.append(root)
        doc.nodes.append(BrowserNode(parentID: root.id, frame: CGRect(x: 500, y: 2, width: 300, height: 400), isCollapsed: true))
        doc.annotations.append(Annotation(kind: .text, rect: CGRect(x: 0, y: 0, width: 10, height: 10), text: "hi", scale: 2))
        doc.annotations.append(Annotation(kind: .arrow, points: [.zero, CGPoint(x: 5, y: 5)]))
        doc.activeNodeID = root.id
        doc.closedTabs = [ClosedTabs(nodes: [BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300), url: "https://closed.example")],
                                     closedAt: Date(timeIntervalSince1970: 1_700_000_100))]
        return doc
    }

    @Test func datesRoundTripExactlyAndOldFormatsStillLoad() throws {
        var doc = CanvasDocument(nodes: [BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300), createdAt: Date())])
        doc.closedTabs = [ClosedTabs(nodes: [], closedAt: Date())]
        #expect(try DocumentStorage.decode(DocumentStorage.encode(doc)) == doc)
        let iso = #"{"nodes":[{"id":"6B1D3A4E-1C4F-4D8B-9F7E-0D2B9C1A5E11","frame":[[0,0],[400,300]],"createdAt":"2026-01-02T03:04:05Z"}],"closedTabs":[{"nodes":[],"closedAt":"2026-01-02T03:04:05.250Z"}]}"#
        let decoded = try DocumentStorage.decode(Data(iso.utf8))
        #expect(decoded.nodes.first?.createdAt == Date(timeIntervalSince1970: 1767323045))
        #expect(decoded.closedTabs.first?.closedAt == Date(timeIntervalSince1970: 1767323045.25))
    }

    @Test func roundTrips() throws {
        let doc = sample()
        let decoded = try DocumentStorage.decode(DocumentStorage.encode(doc))
        #expect(decoded == doc)
    }

    @Test func focusModeIsSavedAndOldFilesLoadWithoutIt() throws {
        let node = BrowserNode(frame: CGRect(x: 0, y: 0, width: 400, height: 300), url: "https://example.com")
        var doc = CanvasDocument(nodes: [node])
        doc.focusModeTabID = node.id
        let decoded = try DocumentStorage.decode(DocumentStorage.encode(doc))
        #expect(decoded.focusModeTabID == node.id)
        let old = try DocumentStorage.decode(Data(#"{"version":2,"nodes":[]}"#.utf8))
        #expect(old.focusModeTabID == nil)
    }

    @Test func readsVersionOneFiles() throws {
        // A file written by the first release: no version-2 fields, annotations without scale.
        let json = """
        {"version":1,"camera":{"origin":[-80,-120],"zoom":0.75},
         "nodes":[{"id":"5D7C9D7E-3F0B-4B8A-9B7A-1C2D3E4F5A6B","frame":[[0,0],[1024,720]],"url":"https://en.wikipedia.org","title":"Wikipedia","isCollapsed":false}],
         "annotations":[{"id":"6D7C9D7E-3F0B-4B8A-9B7A-1C2D3E4F5A6B","kind":"rectangle","rect":[[1,2],[3,4]],"points":[],"text":"","seed":7,"layer":"front",
           "style":{"strokeColor":"ink","fillStyle":"hachure","strokeWidth":2,"dash":"solid","sloppiness":1,"fontFamily":"hand","fontSize":28,"opacity":1}}]}
        """
        let doc = try DocumentStorage.decode(Data(json.utf8))
        #expect(doc.nodes.count == 1)
        #expect(doc.nodes[0].title == "Wikipedia")
        #expect(doc.nodes[0].pageZoom == 1)
        #expect(doc.annotations.first?.scale == 1)
        #expect(doc.closedTabs.isEmpty)
        #expect(doc.version == CanvasDocument.currentVersion)
    }

    @Test func skipsDamagedEntriesInsteadOfLosingEverything() throws {
        let json = """
        {"nodes":[
            {"id":"5D7C9D7E-3F0B-4B8A-9B7A-1C2D3E4F5A6B","frame":[[0,0],[1024,720]],"url":"https://kept.example"},
            {"id":"not-a-uuid","frame":[[0,0],[1,1]]},
            {"frame":"garbage"},
            {"id":"7D7C9D7E-3F0B-4B8A-9B7A-1C2D3E4F5A6B","frame":[[10,10],[500,400]],"title":"also kept","futureField":{"x":1}}
         ],
         "annotations":[{"kind":"spaceship"}],
         "camera":"broken",
         "somethingFromTheFuture":true}
        """
        let doc = try DocumentStorage.decode(Data(json.utf8))
        #expect(doc.nodes.map(\.url) == ["https://kept.example", ""])
        #expect(doc.nodes[1].title == "also kept")
        #expect(doc.annotations.isEmpty)
        #expect(doc.camera.zoom > 0)
    }

    @Test func nonFiniteNumbersCanStillBeSaved() throws {
        var doc = sample()
        doc.nodes[0].frame.origin.x = .nan
        doc.nodes[0].frame.size.width = .infinity
        doc.annotations[1].points.append(CGPoint(x: CGFloat.nan, y: 1))
        doc.camera.zoom = .nan
        let decoded = try DocumentStorage.decode(DocumentStorage.encode(doc))
        #expect(decoded.nodes[0].frame.origin.x == 0)
        #expect(decoded.nodes[0].frame.width.isFinite)
        #expect(decoded.annotations[1].points.count == 2)
        #expect(decoded.camera.zoom.isFinite && decoded.camera.zoom > 0)
    }
}

@Suite struct DocumentStorageTests {
    func storage(_ directory: URL = Fixtures.temporaryDirectory(), interval: TimeInterval = 300) -> DocumentStorage {
        DocumentStorage(directory: directory, backupInterval: interval, keepRecent: 3, keepDaily: 2)
    }

    func document(tabs: Int) -> CanvasDocument {
        CanvasDocument(nodes: (0 ..< tabs).map { BrowserNode(frame: CGRect(x: CGFloat($0) * 1100, y: 0, width: 1024, height: 720), url: "https://example.com/\($0)") })
    }

    @Test func freshDirectoryHasNothing() {
        if case .fresh = storage().load() {} else { Issue.record("expected .fresh") }
    }

    @Test func savesAndLoads() throws {
        let s = storage()
        let doc = document(tabs: 3)
        try s.save(doc)
        #expect(s.load().document == doc.sanitized())
    }

    @Test func savingNeverLeavesTemporaryFiles() throws {
        let s = storage()
        for i in 0 ..< 5 { try s.save(document(tabs: i)) }
        let files = try FileManager.default.contentsOfDirectory(atPath: s.directory.path)
        #expect(Set(files) == ["canvas.json", "Backups"])
    }

    @Test func damagedFileIsMovedAsideAndABackupIsLoaded() throws {
        let s = storage()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        try s.save(document(tabs: 4), now: start)
        try Data("{ this is not json".utf8).write(to: s.fileURL)
        guard case let .recovered(doc, backup, damaged) = s.load(now: start.addingTimeInterval(60)) else {
            Issue.record("expected recovery")
            return
        }
        #expect(doc.nodes.count == 4)
        #expect(backup.path.contains("Backups"))
        let damagedURL = try #require(damaged)
        #expect(String(decoding: try Data(contentsOf: damagedURL), as: UTF8.self) == "{ this is not json")
        #expect(!FileManager.default.fileExists(atPath: s.fileURL.path))
    }

    @Test func damagedFileWithoutBackupsIsKept() throws {
        let s = storage()
        try FileManager.default.createDirectory(at: s.directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: s.fileURL)
        guard case let .unrecoverable(damaged) = s.load() else {
            Issue.record("expected .unrecoverable")
            return
        }
        #expect(damaged.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test func missingFileIsRecoveredFromBackups() throws {
        let s = storage()
        try s.save(document(tabs: 2))
        try FileManager.default.removeItem(at: s.fileURL)
        guard case let .recovered(doc, _, damaged) = s.load() else {
            Issue.record("expected recovery")
            return
        }
        #expect(doc.nodes.count == 2)
        #expect(damaged == nil)
    }

    @Test func skipsUnreadableBackups() throws {
        let s = storage(interval: 10)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        try s.save(document(tabs: 1), now: start)
        try s.save(document(tabs: 2), now: start.addingTimeInterval(20))
        try Data("broken".utf8).write(to: s.backups()[0].url)
        try FileManager.default.removeItem(at: s.fileURL)
        #expect(s.load().document?.nodes.count == 1)
    }

    @Test func backupsAreTakenAtMostEveryInterval() throws {
        let s = storage(interval: 300)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(try s.save(document(tabs: 1), now: start) != nil)
        #expect(try s.save(document(tabs: 2), now: start.addingTimeInterval(100)) == nil)
        #expect(try s.save(document(tabs: 3), now: start.addingTimeInterval(301)) != nil)
        #expect(s.backups().count == 2)
        #expect(try s.loadBackup(s.backups()[0]).nodes.count == 3)
    }

    @Test func oldBackupsArePruned() throws {
        let s = storage(interval: 1)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0 ..< 10 { try s.save(document(tabs: i), now: start.addingTimeInterval(Double(i) * 60)) }
        #expect(s.backups().count == 3)
        #expect(try s.loadBackup(s.backups()[0]).nodes.count == 9)
    }

    @Test func explicitBackupsAreAlwaysWritten() throws {
        let s = storage()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        try s.backup(document(tabs: 1), now: now)
        try s.backup(document(tabs: 2), now: now)
        #expect(s.backups().count == 2)
    }

    @Test func retentionKeepsRecentAndDailySnapshots() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        // Newest first: four from today, then one per day going back ten days.
        let today = (0 ..< 4).map { now.addingTimeInterval(-Double($0) * 600) }
        let older = (1 ... 10).map { now.addingTimeInterval(-Double($0) * 86400) }
        let keep = BackupRetention.keep(dates: today + older, now: now, recent: 2, daily: 5, calendar: calendar)
        #expect(keep.contains(0) && keep.contains(1))
        #expect(!keep.contains(2) && !keep.contains(3))
        let keptOlder = keep.filter { $0 >= 4 }.count
        #expect(keptOlder == 5)
    }

    @Test func backupNamesRoundTrip() {
        let date = Date(timeIntervalSince1970: 1_700_000_123)
        let name = "canvas-\(DocumentStorage.stamp(date)).json"
        #expect(DocumentStorage.date(fromBackupName: name) == date)
        #expect(DocumentStorage.date(fromBackupName: "canvas-\(DocumentStorage.stamp(date))-2.json") == date)
        #expect(DocumentStorage.date(fromBackupName: "notes.json") == nil)
    }
}

@Suite struct TabStateStoreTests {
    @Test func storesAndPrunesTabState() throws {
        let store = TabStateStore(directory: Fixtures.temporaryDirectory().appendingPathComponent("Sessions"))
        let keep = UUID(), drop = UUID()
        try store.write(Data([1, 2, 3]), for: keep)
        try store.write(Data([4]), for: drop)
        #expect(store.read(keep) == Data([1, 2, 3]))
        store.prune(keeping: [keep])
        #expect(store.read(keep) != nil)
        #expect(store.read(drop) == nil)
        store.remove(keep)
        #expect(store.read(keep) == nil)
    }
}
