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
