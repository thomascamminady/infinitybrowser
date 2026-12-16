import AppKit
import WebKit

/// Saves downloads to ~/Downloads and reveals them in Finder when done.
@MainActor
final class DownloadManager: NSObject, WKDownloadDelegate {
    static let shared = DownloadManager()
    /// `browser.revealDownloads`.
    var revealWhenDone = true
    private var destinations: [ObjectIdentifier: URL] = [:]

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let folder = URL.downloadsDirectory
        let name = (suggestedFilename as NSString).deletingPathExtension
        let ext = (suggestedFilename as NSString).pathExtension
        var candidate = folder.appending(path: suggestedFilename)
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            counter += 1
            candidate = folder.appending(path: ext.isEmpty ? "\(name) \(counter)" : "\(name) \(counter).\(ext)")
        }
        destinations[ObjectIdentifier(download)] = candidate
        return candidate
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let url = destinations.removeValue(forKey: ObjectIdentifier(download)), revealWhenDone {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        destinations.removeValue(forKey: ObjectIdentifier(download))
        NSAlert(error: error).runModal()
    }
}

/// Small in-memory favicon cache keyed by icon URL.
@MainActor
final class FaviconCache {
    static let shared = FaviconCache()
    private var cache: [URL: NSImage] = [:]

    func image(for url: URL, completion: @escaping @MainActor (NSImage?) -> Void) {
        if let cached = cache[url] { return completion(cached) }
        Task {
            let data = try? await URLSession.shared.data(from: url).0
            let image = data.flatMap(NSImage.init(data:))
            if let image { self.cache[url] = image }
            completion(image)
        }
    }
}

/// Built-in pages shown for new tabs and failed loads.
enum StartPage {
    static let style = """
    <style>
      :root { color-scheme: light dark; }
      body { font: 15px -apple-system, system-ui; margin: 0; height: 100vh; display: flex;
             align-items: center; justify-content: center; background: Canvas; color: CanvasText; }
      main { max-width: 520px; padding: 32px; text-align: center; }
      h1 { font-size: 28px; font-weight: 650; margin: 0 0 8px; letter-spacing: -0.02em; }
      p { opacity: .7; line-height: 1.5; }
      kbd { font: 12px ui-monospace, monospace; padding: 2px 6px; border-radius: 5px;
            border: 1px solid color-mix(in srgb, CanvasText 25%, transparent); }
      ul { text-align: left; opacity: .75; line-height: 1.9; padding-left: 20px; }
    </style>
    """

    static let html = """
    <!doctype html><html><head><meta charset="utf-8"><title>New Tab</title>\(style)</head><body><main>
      <h1>∞ Infinity Browser</h1>
      <p>Type an address or a search into the bar above.</p>
      <ul>
        <li><kbd>⌘</kbd>-click a link to open it as a child tab</li>
        <li>Drag the <b>⊕</b> beside a tab onto another tab to connect them</li>
        <li><kbd>⌘T</kbd> new tab · <kbd>⇧⌘T</kbd> reopen closed tab · <kbd>⇧1</kbd> fit everything</li>
        <li><kbd>⌥</kbd> + arrow keys walk the tree · <kbd>⌥⌘L</kbd> tidy up</li>
        <li><kbd>R</kbd> <kbd>O</kbd> <kbd>A</kbd> <kbd>P</kbd> <kbd>T</kbd> draw shapes, arrows, ink and text</li>
        <li><kbd>⌘,</kbd> opens the config file: every setting lives there</li>
      </ul>
    </main></body></html>
    """

    static func error(_ message: String, url: String?) -> String {
        let escapedURL = (url ?? "").replacingOccurrences(of: "<", with: "&lt;")
        let escapedMessage = message.replacingOccurrences(of: "<", with: "&lt;")
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>Can't open page</title>\(style)</head><body><main>
          <h1>Can't open this page</h1><p>\(escapedMessage)</p><p><code>\(escapedURL)</code></p>
        </main></body></html>
        """
    }
}

/// A tab's page. Its context menu uses Safari's words for what each item does here: "Open Link in
/// New Tab" opens a child tab next to this one, "Open Link in New Canvas" a new canvas, and "Open
/// Link in New Private Tab" a private child tab. Chosen from the menu, a link opens the way
/// ⌘-click opens it (behind you, unless `spawn.commandClick` says otherwise); a page's own
/// target=_blank links and window.open() still come to the front.
final class BrowserWebView: WKWebView {
    enum PopupDestination { case newTab, newCanvas, privateTab }
    /// Set by the extra menu items until WebKit asks for the new web view.
    var nextPopup: PopupDestination?

    private static let newTabTitles = [
        "WKMenuItemIdentifierOpenLinkInNewWindow": "Open Link in New Tab",
        "WKMenuItemIdentifierOpenImageInNewWindow": "Open Image in New Tab",
        "WKMenuItemIdentifierOpenFrameInNewWindow": "Open Frame in New Tab",
        "WKMenuItemIdentifierOpenMediaInNewWindow": "Open Video in New Tab",
    ]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // WebKit's "… in New Window" items, each in front of its own (kept, hidden: WebKit still
        // runs it, flagged so the new tab opens like a ⌘-clicked link).
        for (index, item) in menu.items.enumerated().reversed() {
            guard let id = item.identifier?.rawValue, let title = Self.newTabTitles[id], !item.isHidden else { continue }
            let replacement = NSMenuItem(title: title, action: #selector(openInNewTab(_:)), keyEquivalent: "")
            replacement.target = self
            replacement.representedObject = item
            replacement.image = item.image
            item.isHidden = true
            menu.insertItem(replacement, at: index)
        }
        guard let index = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierOpenLinkInNewWindow" }) else { return }
        let original = menu.items[index]
        for (offset, (title, selector)) in [("Open Link in New Private Tab", #selector(openLinkInPrivateTab(_:))),
                                            ("Open Link in New Canvas", #selector(openLinkInNewCanvas(_:)))].enumerated() {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            item.representedObject = original
            menu.insertItem(item, at: index + 1 + offset)
        }
    }

    @objc private func openInNewTab(_ sender: NSMenuItem) { openLink(from: sender, in: .newTab) }
    @objc private func openLinkInNewCanvas(_ sender: NSMenuItem) { openLink(from: sender, in: .newCanvas) }
    @objc private func openLinkInPrivateTab(_ sender: NSMenuItem) { openLink(from: sender, in: .privateTab) }

    /// Runs WebKit's own "open in new window" so it hands over the link, flagged for where it goes.
    private func openLink(from sender: NSMenuItem, in destination: PopupDestination) {
        guard let original = sender.representedObject as? NSMenuItem, let action = original.action else { return }
        nextPopup = destination
        NSApp.sendAction(action, to: original.target, from: original)
        // WebKit asks right away; don't let a stale flag catch a later popup.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.nextPopup = nil }
    }
}
