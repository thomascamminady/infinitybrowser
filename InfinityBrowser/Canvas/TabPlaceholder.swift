import AppKit

/// What a tab shows until its page has drawn something: the site's initial, the site and the
/// page's title, instead of an empty white box. Zoomed far out, tabs don't load at all
/// (`tabs.lazyLoadMinZoom`), so in an overview this is how unread tabs are told apart.
///
/// A small still image, like a zoomed-out snapshot: cheap to keep and to scale.
enum TabPlaceholder {
    /// In points, drawn 1:1 in pixels: about what a tab covers on a Retina screen when zoomed out
    /// far enough not to load.
    static let size = CGSize(width: 360, height: 248)

    struct Content: Equatable {
        var title: String
        var url: String
        /// The tab's or tree's color; otherwise one is picked from the site's name.
        var tint: String?
        var isDark: Bool
    }

    static func image(_ content: Content) -> NSImage {
        let pixelsWide = Int(size.width), pixelsHigh = Int(size.height)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return NSImage(size: size) }
        rep.size = size
        let appearance = NSAppearance(named: content.isDark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        // Flip so y grows downward, like the tab.
        context.cgContext.translateBy(x: 0, y: size.height)
        context.cgContext.scaleBy(x: 1, y: -1)
        appearance.performAsCurrentDrawingAppearance { draw(content) }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    private static func draw(_ content: Content) {
        NSColor.textBackgroundColor.setFill()
        CGRect(origin: .zero, size: size).fill()

        let pad: CGFloat = 26
        var top = pad
        // The site, under a tile with its initial; a tab without an address has only its title.
        if let site = site(of: content.url) {
            let tint = content.tint.flatMap(NSColor.init(hex:)) ?? color(for: siteName(of: content.url) ?? site)
            let tile = CGRect(x: pad, y: pad, width: 52, height: 52)
            tint.setFill()
            NSBezierPath(roundedRect: tile, xRadius: 12, yRadius: 12).fill()
            let letter = NSAttributedString(string: initial(of: content.url, title: content.title), attributes: [
                .font: NSFont.systemFont(ofSize: 30, weight: .bold),
                .foregroundColor: NSColor.white,
            ])
            let letterSize = letter.size()
            letter.draw(at: CGPoint(x: tile.midX - letterSize.width / 2, y: tile.midY - letterSize.height / 2))
            let siteText = NSAttributedString(string: site, attributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let height = siteText.size().height
            siteText.draw(with: CGRect(x: tile.maxX + 14, y: tile.midY - height / 2, width: size.width - tile.maxX - 14 - pad, height: height),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            top = tile.maxY + 20
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineHeightMultiple = 0.95
        let title = NSAttributedString(string: displayTitle(content.title, url: content.url), attributes: [
            .font: NSFont.systemFont(ofSize: 30, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ])
        title.draw(with: CGRect(x: pad, y: top, width: size.width - 2 * pad, height: size.height - top - pad / 2),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: Names

    /// The address as people say it: "en.wikipedia.org", without "www.".
    static func site(of url: String) -> String? {
        guard let host = URL(string: url)?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The site's own name: "wikipedia" for en.wikipedia.org, "bbc" for www.bbc.co.uk.
    static func siteName(of url: String) -> String? {
        guard let host = site(of: url) else { return nil }
        var parts = host.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return parts.first }
        parts.removeLast()
        // Second-level suffixes like .co.uk and .com.au.
        if parts.count >= 2, ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"].contains(parts.last!) { parts.removeLast() }
        return parts.last
    }

    static func initial(of url: String, title: String) -> String {
        let name = siteName(of: url) ?? title
        return name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
    }

    /// The title without a trailing " - Site" when the site is shown anyway.
    static func displayTitle(_ title: String, url: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return site(of: url) ?? "New Tab" }
        guard let name = siteName(of: url)?.lowercased() else { return trimmed }
        for separator in [" - ", " | ", " — ", " – ", " · "] {
            guard let range = trimmed.range(of: separator, options: .backwards) else { continue }
            let suffix = trimmed[range.upperBound...].lowercased()
            let compact = suffix.replacingOccurrences(of: " ", with: "")
            if compact == name || compact.hasPrefix(name) || name.hasPrefix(compact) {
                let rest = trimmed[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        return trimmed
    }

    /// A steady color for a site without one of its own.
    static func color(for name: String) -> NSColor {
        let palette: [NSColor] = ["#5B5BD6", "#12A594", "#E5484D", "#F76B15", "#8E4EC6", "#0090FF", "#E93D82", "#46A758"]
            .compactMap(NSColor.init(hex:))
        let hash = name.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        return palette[Int(hash % UInt32(palette.count))]
    }
}
