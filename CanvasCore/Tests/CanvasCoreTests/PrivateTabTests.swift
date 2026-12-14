import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct PrivateTabTests {
    private func tab(_ x: CGFloat, parent: UUID? = nil, isPrivate: Bool = false) -> BrowserNode {
        BrowserNode(parentID: parent, frame: CGRect(x: x, y: 0, width: 100, height: 80), url: "https://example.com/\(x)", isPrivate: isPrivate)
    }

    @Test func privateTabsAreLeftOutOfTheSavedCanvas() throws {
        let root = tab(0)
        let secret = tab(200, parent: root.id, isPrivate: true)
        let below = tab(400, parent: secret.id)
        var doc = CanvasDocument(nodes: [root, secret, below])
        doc.activeNodeID = secret.id
        doc.focusModeTabID = secret.id
        doc.groups = [TabGroup(title: "Reading", members: [root.id, secret.id])]

        let saved = doc.withoutPrivateTabs()
        #expect(saved.nodes.map(\.id) == [root.id, below.id])
        #expect(saved.node(below.id)?.parentID == root.id, "a child moves up, as when its parent closes")
        #expect(saved.activeNodeID == nil)
        #expect(saved.focusModeTabID == nil)
        #expect(saved.groups.first?.members == [root.id])
        #expect(doc.nodes.count == 3, "the open canvas keeps them")

        let data = try JSONEncoder().encode(doc)
        #expect(!String(decoding: data, as: UTF8.self).contains("isPrivate"), "the flag itself is never written")
    }

    @Test func closedPrivateTabsAreForgottenToo() {
        let root = tab(0)
        let secret = tab(200, parent: root.id, isPrivate: true)
        let open = tab(400)
        var doc = CanvasDocument(nodes: [root, secret, open])
        doc.close([secret.id], remember: 10)
        doc.close([open.id, root.id], remember: 10)
        #expect(doc.closedTabs.count == 2)

        let saved = doc.withoutPrivateTabs()
        #expect(saved.closedTabs.count == 1)
        #expect(saved.closedTabs[0].nodes.allSatisfy { !$0.isPrivate })
        #expect(doc.withoutPrivateTabs() == saved.withoutPrivateTabs())
    }

    @Test func aCanvasWithoutPrivateTabsIsUnchanged() {
        let doc = CanvasDocument(nodes: [tab(0), tab(200)])
        #expect(doc.withoutPrivateTabs() == doc)
    }
}
