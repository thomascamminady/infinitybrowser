import CoreGraphics
import Foundation
import Testing
@testable import CanvasCore

@Suite struct GroupTests {
    private func document(tabs count: Int) -> CanvasDocument {
        CanvasDocument(nodes: (0..<count).map { BrowserNode(frame: CGRect(x: CGFloat($0) * 500, y: 0, width: 400, height: 300)) })
    }

    @Test func groupingAndBounds() throws {
        var doc = document(tabs: 3)
        let idResult = doc.group([doc.nodes[0].id, doc.nodes[1].id], title: "Research")
        let id = try #require(idResult)
        let index = GroupIndex(doc)
        #expect(index.parent[doc.nodes[0].id] == id)
        #expect(index.parent[doc.nodes[2].id] == nil)
        let frames = Dictionary(uniqueKeysWithValues: doc.nodes.map { ($0.id, $0.frame) })
        let bounds = try #require(index.bounds(of: id, padding: 10) { frames[$0] })
        #expect(bounds == CGRect(x: -10, y: -10, width: 920, height: 320))
    }

    @Test func groupingInsideAGroupNests() throws {
        var doc = document(tabs: 3)
        let outerResult = doc.group(doc.nodes.map(\.id), title: "Outer")
        let outer = try #require(outerResult)
        let innerResult = doc.group([doc.nodes[1].id, doc.nodes[2].id], title: "Inner")
        let inner = try #require(innerResult)
        let index = GroupIndex(doc)
        #expect(index.parent[inner] == outer)
        #expect(index.parent[doc.nodes[2].id] == inner)
        #expect(index.depth(of: inner) == 1)
        #expect(Set(index.contents(of: outer)) == Set(doc.nodes.map(\.id)))
        #expect(index.ordered == [outer, inner])
    }

    @Test func groupingAcrossGroupsMovesMembers() throws {
        var doc = document(tabs: 4)
        let aResult = doc.group([doc.nodes[0].id, doc.nodes[1].id], title: "A")
        let a = try #require(aResult)
        doc.group([doc.nodes[2].id, doc.nodes[3].id], title: "B")
        let cResult = doc.group([doc.nodes[1].id, doc.nodes[2].id], title: "C")
        let c = try #require(cResult)
        let index = GroupIndex(doc)
        #expect(index.parent[doc.nodes[1].id] == c)
        #expect(index.parent[c] == nil)
        #expect(index.byID[a]?.members == [doc.nodes[0].id])
    }

    @Test func ungroupHandsMembersToTheOuterGroup() throws {
        var doc = document(tabs: 3)
        let outerResult = doc.group(doc.nodes.map(\.id), title: "Outer")
        let outer = try #require(outerResult)
        let innerResult = doc.group([doc.nodes[1].id], title: "Inner")
        let inner = try #require(innerResult)
        doc.ungroup(inner)
        let index = GroupIndex(doc)
        #expect(index.byID[inner] == nil)
        #expect(index.parent[doc.nodes[1].id] == outer)
    }

    @Test func closingTheLastTabRemovesTheGroupAndReopeningRestoresIt() throws {
        var doc = document(tabs: 2)
        let idResult = doc.group([doc.nodes[0].id], title: "Solo")
        let id = try #require(idResult)
        let tab = doc.nodes[0].id
        doc.group([doc.nodes[1].id], title: "Other")
        // The group survives while it has a member; closing its only tab empties and removes it.
        doc.close([tab], remember: 10)
        #expect(!doc.groups.contains { $0.id == id })
        // With a second member the group stays, and the reopened tab returns to it.
        var doc2 = document(tabs: 3)
        let keptResult = doc2.group([doc2.nodes[0].id, doc2.nodes[1].id], title: "Pair")
        let kept = try #require(keptResult)
        doc2.close([doc2.nodes[0].id], remember: 10)
        let reopened = doc2.reopenLastClosed()
        #expect(GroupIndex(doc2).parent[reopened[0]] == kept)
    }

    @Test func pruningDropsCyclesDuplicatesAndStaleMembers() {
        var doc = document(tabs: 2)
        let a = UUID(), b = UUID()
        doc.groups = [
            TabGroup(id: a, title: "A", members: [b, doc.nodes[0].id, UUID()]),
            TabGroup(id: b, title: "B", members: [a, doc.nodes[0].id, doc.nodes[1].id]),
            TabGroup(id: a, title: "dup", members: []),
        ]
        doc.pruneGroups()
        let index = GroupIndex(doc)
        #expect(doc.groups.count == 2)
        // No cycle remains, and each tab is in exactly one group.
        #expect(!(index.byID[a]?.members.contains(b) == true && index.byID[b]?.members.contains(a) == true))
        let memberships = doc.groups.flatMap(\.members).filter { $0 == doc.nodes[0].id }
        #expect(memberships.count == 1)
    }

    @Test func groupsAndLabelsRoundTrip() throws {
        var doc = document(tabs: 2)
        doc.nodes[0].label = "Read later"
        doc.nodes[0].color = "#E5484D"
        doc.group([doc.nodes[0].id], title: "Inbox", color: "#12A594")
        let data = try DocumentStorage.encode(doc)
        let back = try DocumentStorage.decode(data)
        #expect(back.groups == doc.groups)
        #expect(back.nodes[0].label == "Read later")
        #expect(back.nodes[0].displayName == "Read later")
    }
}
