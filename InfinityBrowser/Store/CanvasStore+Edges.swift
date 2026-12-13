import CanvasCore
import CoreGraphics
import Foundation

extension CanvasStore {
    /// Every visible edge, keyed by its child tab, routed together in world space so edges that
    /// share a side of a tab fan out instead of piling up. The canvas, minimap and hit testing all
    /// draw from this, so they agree. Cached until the document or config changes; rebuilt every
    /// frame while tabs animate.
    var edgeRoutes: [UUID: EdgeRoute] {
        let animating = canvas?.hasDisplayOverrides ?? false
        if !animating, let cached = edgeRoutesCache, cached.revision == revision { return cached.routes }
        let visible = structure.visibleIDs
        let index = document.index
        var requests: [EdgeRequest] = []
        requests.reserveCapacity(document.nodes.count)
        for node in document.nodes {
            guard let parentID = node.parentID, visible.contains(node.id), visible.contains(parentID),
                  let parent = index.byID[parentID] else { continue }
            requests.append(EdgeRequest(child: node.id, parent: parentID,
                                        from: canvas?.displayFrame(parent) ?? parent.frame,
                                        to: canvas?.displayFrame(node) ?? node.frame))
        }
        let edges = config.edges
        let routes = EdgeRouter.routes(requests, style: edges.style, cornerRadius: edges.cornerRadius, spread: edges.spreadEnds,
                                       preferring: edges.followLayoutDirection ? config.layout.direction.edgeAxis : nil)
        if !animating { edgeRoutesCache = (revision, routes) }
        return routes
    }

    /// The axis new edges prefer (for previews of edges that don't exist yet).
    var edgeAxis: EdgeAxis? { config.edges.followLayoutDirection ? config.layout.direction.edgeAxis : nil }
}
