import CanvasCore
import Foundation
import Testing
import WebKit
@testable import InfinityBrowser

@MainActor
@Suite struct PasswordStoreTests {
    @Test func passwordsAreSavedEncryptedAndComeBack() async throws {
        let environment = AppEnvironment.testing()
        let settings = ConfigStore(fileURL: environment.configURL)
        let first = PasswordStore(environment: environment, settings: settings)
        #expect(await first.ready())
        first.save(host: "www.example.com", username: "me", password: "hunter2-test")

        let file = try Data(contentsOf: first.fileURL)
        #expect(!String(decoding: file, as: UTF8.self).contains("hunter2-test"))
        let keyFile = environment.dataDirectory.appendingPathComponent("PasswordKey")
        let permissions = try FileManager.default.attributesOfItem(atPath: keyFile.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)

        let second = PasswordStore(environment: environment, settings: settings)
        #expect(await second.ready())
        #expect(second.logins(for: "example.com").map(\.username) == ["me"])
    }

    @Test func aVaultWithoutItsKeyIsLeftAlone() async throws {
        let environment = AppEnvironment.testing()
        let settings = ConfigStore(fileURL: environment.configURL)
        let first = PasswordStore(environment: environment, settings: settings)
        #expect(await first.ready())
        first.save(host: "example.com", username: "me", password: "pw")
        let before = try Data(contentsOf: first.fileURL)
        try FileManager.default.removeItem(at: environment.dataDirectory.appendingPathComponent("PasswordKey"))

        let second = PasswordStore(environment: environment, settings: settings)
        #expect(await second.ready() == false)
        if case .failed = second.state {} else { Issue.record("expected a failed state, got \(second.state)") }
        #expect(second.save(host: "example.com", username: "you", password: "x") == nil)
        #expect(try Data(contentsOf: first.fileURL) == before)
    }

    @Test func signingInAsksToSaveOnce() async {
        let store = makeStore()
        let tab = UUID()
        await store.offerToSavePassword(tab: tab, host: "example.com", username: "me", password: "pw", generated: false).value
        #expect(store.passwordPrompt?.username == "me")
        #expect(store.passwordPrompt?.replacing == nil)
        store.savePromptedPassword()
        #expect(store.passwordPrompt == nil)
        #expect(store.passwords.logins(for: "example.com").count == 1)

        await store.offerToSavePassword(tab: tab, host: "example.com", username: "me", password: "pw", generated: false).value
        #expect(store.passwordPrompt == nil, "already saved")
        await store.offerToSavePassword(tab: tab, host: "example.com", username: "me", password: "new", generated: false).value
        #expect(store.passwordPrompt?.replacing != nil, "a changed password asks to update")
        store.dismissPasswordPrompt()

        await store.offerToSavePassword(tab: tab, host: "nope.com", username: "me", password: "pw", generated: false).value
        if let prompt = store.passwordPrompt { store.neverSavePasswords(onPromptedSite: prompt) }
        await store.offerToSavePassword(tab: tab, host: "nope.com", username: "other", password: "pw2", generated: false).value
        #expect(store.passwordPrompt == nil, "never for this website")
    }

    @Test func aSuggestedPasswordIsSavedWithoutAsking() async {
        let store = makeStore()
        await store.offerToSavePassword(tab: UUID(), host: "new.example", username: "me", password: "abcdef-ghijkm-Npqrs2", generated: true).value
        #expect(store.passwordPrompt == nil)
        #expect(store.passwords.logins(for: "new.example").first?.password == "abcdef-ghijkm-Npqrs2")
        #expect(store.notices.contains { $0.title == "Saved your new password" })
    }

    @Test func turnedOffMeansNoPrompts() async {
        let store = makeStore(config: #"{ "passwords": { "enabled": false } }"#)
        await store.offerToSavePassword(tab: UUID(), host: "example.com", username: "me", password: "pw", generated: false).value
        #expect(store.passwordPrompt == nil)
    }
}

/// The page script, run in a real web view.
@MainActor
@Suite struct AutoFillScriptTests {
    final class Recorder: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var messages: [[String: Any]] = []
        var loaded: CheckedContinuation<Void, Never>?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { messages.append(body) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded?.resume()
            loaded = nil
        }
    }

    private func page(_ body: String, recorder: Recorder) async -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        PasswordAutoFill.install(in: configuration, handler: recorder)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.navigationDelegate = recorder
        await withCheckedContinuation { continuation in
            recorder.loaded = continuation
            webView.loadHTMLString("<!doctype html><html><body>\(body)</body></html>", baseURL: URL(string: "https://example.com/login"))
        }
        return webView
    }

    private func run(_ js: String, in webView: WKWebView, world: WKContentWorld = .page,
                     arguments: [String: Any] = [:]) async throws -> Any? {
        try await webView.callAsyncJavaScript(js, arguments: arguments, in: nil, contentWorld: world)
    }

    private func waitForMessage(_ recorder: Recorder, kind: String) async -> [String: Any]? {
        for _ in 0 ..< 100 {
            if let message = recorder.messages.last(where: { $0["kind"] as? String == kind }) { return message }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    static let signIn = """
    <form id="f"><input id="user" name="username"><input id="pw" type="password"><button>Sign in</button></form>
    <script>
      window.inputs = 0;
      document.getElementById('user').addEventListener('input', () => window.inputs++);
      document.getElementById('f').addEventListener('submit', (e) => e.preventDefault());
    </script>
    """

    @Test func fillsTheFocusedSignInAndOnlyOnItsSite() async throws {
        let recorder = Recorder()
        let webView = await page(Self.signIn, recorder: recorder)
        _ = try await run("document.getElementById('user').focus()", in: webView)
        let focus = await waitForMessage(recorder, kind: "focus")
        #expect(focus?["field"] as? String == "username")
        #expect(focus?["newPassword"] as? Bool == false)

        let elsewhere = try await run("return window.__infinityAutoFill.fill(u, p, 'login', 'other.com')", in: webView,
                                      world: PasswordAutoFill.world, arguments: ["u": "me", "p": "pw"])
        #expect(elsewhere as? Bool == false)
        #expect(try await run("return document.getElementById('pw').value", in: webView) as? String == "")

        let filled = try await run("return window.__infinityAutoFill.fill(u, p, 'login', 'example.com')", in: webView,
                                   world: PasswordAutoFill.world, arguments: ["u": "me", "p": "pw"])
        #expect(filled as? Bool == true)
        #expect(try await run("return document.getElementById('user').value", in: webView) as? String == "me")
        #expect(try await run("return document.getElementById('pw').value", in: webView) as? String == "pw")
        #expect((try await run("return window.inputs", in: webView) as? Int ?? 0) >= 1, "pages hear the input, so frameworks update")
    }

    @Test func pagesCannotSeeTheScript() async throws {
        let recorder = Recorder()
        let webView = await page(Self.signIn, recorder: recorder)
        #expect(try await run("return typeof window.__infinityAutoFill", in: webView) as? String == "undefined")
        #expect(try await run("return !!(window.webkit && webkit.messageHandlers && webkit.messageHandlers.infinityAutoFill)",
                              in: webView) as? Bool == false)
    }

    @Test func sendingTheFormReportsTheSignIn() async throws {
        let recorder = Recorder()
        let webView = await page(Self.signIn, recorder: recorder)
        _ = try await run("""
        document.getElementById('user').value = 'me@example.com';
        document.getElementById('pw').value = 'secret-test';
        document.getElementById('f').requestSubmit();
        """, in: webView)
        let submit = await waitForMessage(recorder, kind: "submit")
        #expect(submit?["username"] as? String == "me@example.com")
        #expect(submit?["password"] as? String == "secret-test")
    }

    @Test func signUpFormsGetAStrongPasswordInBothFields() async throws {
        let recorder = Recorder()
        let webView = await page("""
        <form><input name="email" autocomplete="email">
        <input id="a" type="password" autocomplete="new-password"><input id="b" type="password" autocomplete="new-password"></form>
        """, recorder: recorder)
        _ = try await run("document.getElementById('a').focus()", in: webView)
        let focus = await waitForMessage(recorder, kind: "focus")
        #expect(focus?["newPassword"] as? Bool == true)
        _ = try await run("return window.__infinityAutoFill.fill('', p, 'new', 'example.com')", in: webView,
                          world: PasswordAutoFill.world, arguments: ["p": "abcdef-ghijkm-Npqrs2"])
        #expect(try await run("return document.getElementById('a').value + '|' + document.getElementById('b').value",
                              in: webView) as? String == "abcdef-ghijkm-Npqrs2|abcdef-ghijkm-Npqrs2")
    }
}
