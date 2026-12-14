import AppKit
import CanvasCore
import WebKit

/// Fills in and saves passwords on web pages.
///
/// A script in its own content world, which the page's scripts can't see or call, watches sign-in
/// fields. Clicking one lists the logins saved for the site (and a strong password on sign-up
/// forms); signing in offers to save. Pages get nothing unless you choose a login, and filling
/// checks the frame is still on that site after Touch ID. Only https pages (and http on this Mac)
/// take part.
@MainActor
final class PasswordAutoFill: NSObject, WKScriptMessageHandler {
    static let world = WKContentWorld.world(name: "InfinityBrowserAutoFill")
    static let handlerName = "infinityAutoFill"

    weak var canvas: CanvasView?
    /// The sign-in field each page last focused, for Edit ▸ AutoFill Password.
    private var focused: [ObjectIdentifier: Field] = [:]
    /// The user name typed on the first page of a two-step sign-in.
    private var pendingUsername: [ObjectIdentifier: (site: String, username: String, at: Date)] = [:]
    /// Strong passwords filled in, saved without asking when the form is sent.
    private var generated: [ObjectIdentifier: (host: String, password: String)] = [:]

    struct Field {
        /// `nil`: the main frame.
        var frame: WKFrameInfo?
        var host: String
        var kind: String
        var isNewPassword: Bool
        /// In the frame's viewport, CSS pixels.
        var rect: CGRect
        var isTopFrame: Bool
    }

    /// Adds the script and this handler to a configuration's content controller.
    static func install(in configuration: WKWebViewConfiguration, handler: WKScriptMessageHandler) {
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: world))
        controller.add(handler, contentWorld: world, name: handlerName)
    }

    // MARK: Messages from pages

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let canvas, let webView = message.webView, let body = message.body as? [String: Any],
              let kind = body["kind"] as? String else { return }
        let origin = message.frameInfo.securityOrigin
        let host = LoginSite.normalize(origin.host)
        guard LoginSite.isSecure(scheme: origin.protocol, host: host),
              let nodeView = canvas.nodeViews.values.first(where: { $0.webView === webView }) else { return }
        let page = ObjectIdentifier(webView)

        switch kind {
        case "focus", "click":
            let numbers = (body["rect"] as? [Double]) ?? []
            let rect = numbers.count == 4 ? CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) : .zero
            let field = Field(frame: message.frameInfo, host: host, kind: body["field"] as? String ?? "password",
                              isNewPassword: body["newPassword"] as? Bool ?? false, rect: rect,
                              isTopFrame: message.frameInfo.isMainFrame)
            focused[page] = field
            // Clicking into a field you've already filled just moves the cursor; ⌥⌘A still opens the menu.
            if kind == "click", body["filled"] as? Bool != true { showMenu(for: field, in: webView, atMouse: true) }
        case "username":
            guard let username = body["username"] as? String, !username.isEmpty else { return }
            pendingUsername[page] = (LoginSite.site(of: host), username, Date())
        case "submit":
            guard let password = body["password"] as? String, !password.isEmpty else { return }
            var username = body["username"] as? String ?? ""
            if username.isEmpty, let pending = pendingUsername[page], pending.site == LoginSite.site(of: host),
               Date().timeIntervalSince(pending.at) < 600 {
                username = pending.username
            }
            let wasGenerated = generated[page].map { $0.host == host && $0.password == password } ?? false
            canvas.store.offerToSavePassword(tab: nodeView.nodeID, host: host, username: username, password: password,
                                             generated: wasGenerated)
        default:
            break
        }
    }

    // MARK: The menu

    /// Edit ▸ AutoFill Password: the menu for the sign-in field last focused in this page.
    func showMenuForFocusedField(in webView: WKWebView) {
        let page = ObjectIdentifier(webView)
        let pageHost = LoginSite.normalize(webView.url?.host() ?? "")
        if let field = focused[page], !field.isTopFrame || field.host == pageHost {
            return showMenu(for: field, in: webView, atMouse: false)
        }
        // Nothing reported for this page yet: ask its main frame.
        webView.callAsyncJavaScript("return window.__infinityAutoFill ? window.__infinityAutoFill.focused() : null",
                                    arguments: [:], in: nil, in: Self.world) { [weak self, weak webView] result in
            guard let self, let webView, case let .success(value) = result, let body = value as? [String: Any],
                  let url = webView.url, let host = url.host(), LoginSite.isSecure(scheme: url.scheme ?? "", host: host) else {
                return NSSound.beep()
            }
            let numbers = (body["rect"] as? [Double]) ?? []
            let rect = numbers.count == 4 ? CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) : .zero
            let field = Field(frame: nil, host: LoginSite.normalize(host), kind: body["field"] as? String ?? "password",
                              isNewPassword: body["newPassword"] as? Bool ?? false, rect: rect, isTopFrame: true)
            self.focused[page] = field
            self.showMenu(for: field, in: webView, atMouse: false)
        }
    }

    private func showMenu(for field: Field, in webView: WKWebView, atMouse: Bool) {
        guard let canvas else { return }
        let passwords = canvas.store.passwords
        Task { @MainActor [weak self, weak webView] in
            let loaded = await passwords.ready()
            guard let self, let webView, webView.window != nil else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            let logins = loaded ? passwords.logins(for: field.host) : []
            for login in logins.prefix(10) {
                let name = login.username.isEmpty ? "No User Name" : login.username
                let item = ClosureMenuItem(name, symbol: "key.fill") { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.fill(login, into: field, webView: webView)
                }
                if login.host != field.host { item.subtitle = login.host }
                menu.addItem(item)
            }
            if field.isNewPassword, passwords.config.suggestStrongPasswords {
                if !menu.items.isEmpty { menu.addItem(.separator()) }
                let strong = StrongPassword.make()
                let item = ClosureMenuItem("Use Strong Password", symbol: "key.viewfinder") { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.fillNew(strong, into: field, webView: webView)
                }
                item.subtitle = strong
                menu.addItem(item)
            }
            guard !menu.items.isEmpty else { if !atMouse { NSSound.beep() }; return }
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem("Passwords…", symbol: "list.bullet.rectangle") { [weak self] in
                self?.canvas?.store.browser?.showPasswords()
            })
            menu.popUp(positioning: nil, at: self.menuLocation(for: field, in: webView, atMouse: atMouse), in: webView)
        }
    }

    /// Below the field in the main frame; at the pointer for fields in other frames.
    private func menuLocation(for field: Field, in webView: WKWebView, atMouse: Bool) -> NSPoint {
        if field.isTopFrame, field.rect.width > 0 {
            let zoom = webView.pageZoom
            let x = field.rect.minX * zoom
            let y = (field.rect.maxY + 4) * zoom
            return NSPoint(x: x, y: webView.isFlipped ? y : webView.bounds.height - y)
        }
        if atMouse, let window = webView.window {
            return webView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        }
        return NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
    }

    // MARK: Filling

    private func fill(_ login: SavedLogin, into field: Field, webView: WKWebView) {
        guard let passwords = canvas?.store.passwords else { return }
        Task { @MainActor [weak webView] in
            let reason = "fill in your password for \(login.host)"
            guard await passwords.authenticate(reason: reason), let webView else { return }
            webView.callAsyncJavaScript(
                "return window.__infinityAutoFill.fill(username, password, 'login', site)",
                arguments: ["username": login.username, "password": login.password, "site": LoginSite.site(of: field.host)],
                in: field.frame, in: Self.world
            ) { result in
                if case let .success(value) = result, value as? Bool == true { passwords.markUsed(login.id) }
            }
        }
    }

    private func fillNew(_ password: String, into field: Field, webView: WKWebView) {
        generated[ObjectIdentifier(webView)] = (field.host, password)
        webView.callAsyncJavaScript(
            "return window.__infinityAutoFill.fill('', password, 'new', site)",
            arguments: ["password": password, "site": LoginSite.site(of: field.host)],
            in: field.frame, in: Self.world
        ) { _ in }
    }

    // MARK: The page script

    static let script = #"""
    (() => {
      if (window.__infinityAutoFill) return;
      const post = (message) => { try { webkit.messageHandlers.infinityAutoFill.postMessage(message); } catch (e) {} };
      const textTypes = new Set(['text', 'email', 'tel', '']);
      const isPassword = (el) => el instanceof HTMLInputElement && el.type === 'password';
      const isText = (el) => el instanceof HTMLInputElement && textTypes.has(el.type);
      const usable = (el) => {
        if (el.disabled || el.readOnly) return false;
        const r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden';
      };
      const scopeOf = (el) => el.form || (el.closest && el.closest('form')) || document;
      const passwordsIn = (scope) => [...scope.querySelectorAll('input[type=password]')].filter(usable);
      const userHint = /user|login|email|account|identifier|e-mail/i;
      const userNamed = (el) => /\b(username|email)\b/.test(el.autocomplete || '') || userHint.test(`${el.name} ${el.id} ${el.type}`);
      // The user name: a field marked as one, else the last text field before the password.
      const usernameFor = (scope, pw) => {
        const inputs = [...scope.querySelectorAll('input')].filter((e) => isText(e) && usable(e));
        const marked = inputs.find((e) => /\b(username|email)\b/.test(e.autocomplete || ''));
        if (marked) return marked;
        if (!pw) return inputs.find(userNamed) || null;
        const before = inputs.filter((e) => e.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING);
        return before.length ? before[before.length - 1] : null;
      };
      // New passwords: marked as such, or the last two of several (sign-up, or current + new + confirm).
      const newFields = (pws) => {
        const marked = pws.filter((e) => /new-password/.test(e.autocomplete || ''));
        if (marked.length) return marked;
        if (pws.some((e) => /current-password/.test(e.autocomplete || ''))) return pws.filter((e) => !/current-password/.test(e.autocomplete || ''));
        return pws.length >= 2 ? pws.slice(-2) : [];
      };
      const contextOf = (el) => {
        if (!(el instanceof HTMLInputElement) || !usable(el)) return null;
        const scope = scopeOf(el);
        const pws = passwordsIn(scope);
        if (isPassword(el)) return { scope, pws, field: 'password', element: el, username: usernameFor(scope, pws[0]) };
        if (!isText(el)) return null;
        const username = usernameFor(scope, pws[0]);
        if (username !== el) return null;
        // The first page of a two-step sign-in has a user name and no password.
        if (!pws.length && !userNamed(el)) return null;
        return { scope, pws, field: 'username', element: el, username: el };
      };
      const describe = (ctx) => {
        const r = ctx.element.getBoundingClientRect();
        const fresh = newFields(ctx.pws);
        const isNew = ctx.field === 'password' ? fresh.includes(ctx.element) : (fresh.length > 0 && ctx.pws.length === fresh.length);
        return { field: ctx.field, newPassword: isNew, filled: ctx.element.value.length > 0, rect: [r.left, r.top, r.width, r.height] };
      };
      let active = null;
      document.addEventListener('focusin', (e) => {
        const ctx = contextOf(e.target);
        if (ctx) { active = e.target; post({ kind: 'focus', ...describe(ctx) }); }
      }, true);
      document.addEventListener('click', (e) => {
        if (!e.isTrusted) return;
        const ctx = contextOf(e.target);
        if (ctx) { active = e.target; post({ kind: 'click', ...describe(ctx) }); return; }
        const button = e.target.closest && e.target.closest('button, input[type=submit], input[type=image], [role=button]');
        if (button) capture(scopeOf(button));
      }, true);

      let lastSent = '';
      const capture = (scope) => {
        const all = passwordsIn(scope);
        const filled = all.filter((e) => e.value);
        if (!filled.length) {
          // A user name on its own: remember it for the password page.
          const user = usernameFor(scope, null);
          if (user && user.value.trim() && userNamed(user)) post({ kind: 'username', username: user.value.trim() });
          return;
        }
        const fresh = newFields(all).filter((e) => e.value);
        const password = (fresh.length ? fresh[0] : filled[0]).value;
        const user = usernameFor(scope, all[0]);
        const username = user ? user.value.trim() : '';
        const key = `${username}\u0000${password}`;
        if (key === lastSent) return;
        lastSent = key;
        post({ kind: 'submit', username, password, newPassword: fresh.length > 0 });
      };
      document.addEventListener('submit', (e) => capture(e.target), true);
      document.addEventListener('keydown', (e) => {
        if (e.key === 'Enter' && e.isTrusted && e.target instanceof HTMLInputElement) capture(scopeOf(e.target));
      }, true);
      addEventListener('pagehide', () => { if (active && active.isConnected) capture(scopeOf(active)); }, true);

      const sameSite = (site) => {
        const host = location.hostname.toLowerCase().replace(/^www\./, '');
        return host === site || host.endsWith(`.${site}`);
      };
      const setValue = (el, value) => {
        el.focus();
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
      };
      window.__infinityAutoFill = {
        // Fills the field last focused; refuses if the frame has moved to another site meanwhile.
        fill(username, password, mode, site) {
          if (!sameSite(site)) return false;
          const ctx = contextOf(active && active.isConnected ? active : document.activeElement);
          if (!ctx) return false;
          if (mode === 'new') {
            const targets = newFields(ctx.pws);
            (targets.length ? targets : ctx.pws.slice(-1)).forEach((e) => setValue(e, password));
            return true;
          }
          if (ctx.username && username) setValue(ctx.username, username);
          const fresh = newFields(ctx.pws);
          const current = ctx.pws.find((e) => !fresh.includes(e)) || ctx.pws[0];
          if (current) setValue(current, password);
          return true;
        },
        focused() {
          const ctx = contextOf(active && active.isConnected ? active : document.activeElement);
          return ctx ? describe(ctx) : null;
        },
        report() {
          const ctx = contextOf(active && active.isConnected ? active : document.activeElement);
          if (ctx) post({ kind: 'focus', ...describe(ctx) });
        },
      };
    })();
    """#
}
