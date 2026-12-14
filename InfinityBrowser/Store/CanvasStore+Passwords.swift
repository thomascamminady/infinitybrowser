import AppKit
import CanvasCore

/// "Save this password?", shown after you sign in.
struct PasswordPrompt: Identifiable, Equatable {
    let id = UUID()
    var tab: UUID
    var host: String
    var username: String
    var password: String
    /// The saved login whose password changes, when this is an update.
    var replacing: UUID?
}

extension CanvasStore {
    /// A page sent a sign-in form. Asks to save it, unless it's saved already or you said never
    /// for this site. A strong password this browser suggested is saved without asking.
    @discardableResult
    func offerToSavePassword(tab: UUID, host: String, username: String, password: String, generated: Bool) -> Task<Void, Never> {
        // Nothing from a private tab is kept, sign-ins included.
        guard config.passwords.enabled, !isPrivate(tab) else { return Task {} }
        return Task { @MainActor in
            guard await passwords.ready() else { return }
            let offer = passwords.offer(host: host, username: username, password: password)
            if generated, offer != .nothing {
                passwords.save(host: host, username: username, password: password)
                passwordPrompt = nil
                notices.append(Notice(kind: .info, title: "Saved your new password",
                                      message: "The strong password for \(username.isEmpty ? host : "\(username) on \(host)") is in Passwords (⌥⌘P)."))
                return
            }
            switch offer {
            case .nothing:
                break
            case .save:
                passwordPrompt = PasswordPrompt(tab: tab, host: host, username: username, password: password)
            case let .update(id):
                passwordPrompt = PasswordPrompt(tab: tab, host: host, username: username, password: password, replacing: id)
            }
        }
    }

    func savePromptedPassword() {
        guard let prompt = passwordPrompt else { return }
        passwords.save(host: prompt.host, username: prompt.username, password: prompt.password)
        passwordPrompt = nil
    }

    func neverSavePasswords(onPromptedSite prompt: PasswordPrompt) {
        passwords.neverSave(on: prompt.host)
        passwordPrompt = nil
    }

    func dismissPasswordPrompt() { passwordPrompt = nil }

    /// Edit ▸ AutoFill Password: the saved logins for the focused sign-in field.
    func autoFillPassword() {
        guard let id = focusModeTabID ?? targetNodeID, let webView = webView(for: id) else { return NSSound.beep() }
        canvas?.autofill.showMenuForFocusedField(in: webView)
    }
}
