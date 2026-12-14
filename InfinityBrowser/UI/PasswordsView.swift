import AppKit
import CanvasCore
import SwiftUI
import UniformTypeIdentifiers

/// "Save this password?" under the toolbar after you sign in.
struct PasswordSavePanel: View {
    let store: CanvasStore
    let prompt: PasswordPrompt

    private var who: String { prompt.username.isEmpty ? prompt.host : "\(prompt.username) on \(prompt.host)" }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "key.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.replacing == nil ? "Save this password?" : "Update the saved password?")
                    .font(.system(size: 13, weight: .semibold))
                Text(prompt.replacing == nil ? who : "A new password for \(who).")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 16)
            if prompt.replacing == nil {
                Button("Never for This Website") { store.neverSavePasswords(onPromptedSite: prompt) }
            }
            Button("Not Now") { store.dismissPasswordPrompt() }
            Button(prompt.replacing == nil ? "Save Password" : "Update Password") { store.savePromptedPassword() }
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.regular)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 640)
        .floatingPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt.replacing == nil ? "Save password for \(who)" : "Update password for \(who)")
    }
}

/// App menu ▸ Passwords…: every saved login, after Touch ID or your Mac password.
struct PasswordsView: View {
    @Bindable var passwords: PasswordStore
    @State private var query = ""
    @State private var selection: UUID?
    @State private var message: String?

    private var filtered: [SavedLogin] {
        let words = query.lowercased().split(separator: " ")
        return passwords.vault.logins
            .filter { login in
                let text = "\(login.host) \(login.username) \(login.title ?? "")".lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            .sorted { ($0.host, $0.username) < ($1.host, $1.username) }
    }

    var body: some View {
        Group {
            if passwords.isWindowUnlocked {
                unlocked
            } else {
                locked
            }
        }
        .frame(minWidth: 640, minHeight: 380)
        .task { if !passwords.isWindowUnlocked { await passwords.unlockWindow() } }
        .onDisappear { passwords.lock() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    private var locked: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary)
            if case let .failed(reason) = passwords.state {
                Text("Saved passwords can't be opened").font(.title3.weight(.semibold))
                Text(reason).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Try Again") { Task { _ = await passwords.retry() } }
            } else {
                Text("Passwords are locked").font(.title3.weight(.semibold))
                Text("Unlock with Touch ID or your Mac password to see and edit them.")
                    .foregroundStyle(.secondary)
                Button("Unlock") { Task { await passwords.unlockWindow() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var unlocked: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("\(passwords.vault.logins.count) Passwords") {
                    ForEach(filtered) { login in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(login.host).font(.system(size: 13, weight: .medium))
                            Text(login.username.isEmpty ? "No user name" : login.username)
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .tag(login.id)
                    }
                }
                if !passwords.vault.neverSave.isEmpty {
                    Section("Never Saved") {
                        ForEach(passwords.vault.neverSave.sorted(), id: \.self) { host in
                            HStack {
                                Text(host)
                                Spacer()
                                Button { passwords.allowSaving(on: host) } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .help("Offer to save passwords on \(host) again")
                                    .accessibilityLabel("Offer to save passwords on \(host) again")
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let id = selection, let login = passwords.vault.logins.first(where: { $0.id == id }) {
                LoginDetail(passwords: passwords, original: login) { selection = nil }
                    .id(login.id)
            } else {
                Text(passwords.vault.logins.isEmpty
                     ? "No saved passwords yet. Sign in on a website, or import them from another app."
                     : "Select a password.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(40)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { importCSV() } label: { Label("Import…", systemImage: "square.and.arrow.down") }
                    .help("Import passwords exported from Passwords, Safari, Chrome, Firefox, 1Password, Bitwarden or LastPass (CSV)")
                Button { exportCSV() } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                    .help("Export as CSV for the Passwords app or another password manager")
                    .disabled(passwords.vault.logins.isEmpty)
                Button { passwords.lock() } label: { Label("Lock", systemImage: "lock") }
                    .help("Lock Passwords")
            }
        }
    }

    private func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.message = "Choose the CSV file exported from your password manager."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let result = try passwords.importCSV(text)
            var lines = ["Added \(result.added), updated \(result.updated)."]
            if result.unchanged > 0 { lines.append("\(result.unchanged) were already saved.") }
            if result.skipped > 0 { lines.append("Skipped \(result.skipped) without a website or a password.") }
            let alert = NSAlert()
            alert.messageText = "Imported passwords"
            alert.informativeText = lines.joined(separator: " ")
                + "\n\nThe CSV file isn't encrypted. Move it to the Trash now that its passwords are here?"
            alert.addButton(withTitle: "Move to Trash")
            alert.addButton(withTitle: "Keep File")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.recycle([url])
            }
        } catch PasswordCSV.Failure.unrecognizedColumns(let columns) {
            message = "That file doesn't look like a password export: its columns are \(columns.prefix(8).joined(separator: ", ")). Export as CSV from Passwords (File ▸ Export All Passwords), Chrome, Firefox, 1Password, Bitwarden or LastPass."
        } catch {
            message = "Couldn't import that file: \(error.localizedDescription)"
        }
    }

    private func exportCSV() {
        let alert = NSAlert()
        alert.messageText = "Export passwords?"
        alert.informativeText = "The file won't be encrypted: anyone who can open it can read every password in it. Import it where you need it, then delete it."
        alert.addButton(withTitle: "Export…")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Infinity Browser Passwords.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try passwords.exportCSV().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            message = "Couldn't export: \(error.localizedDescription)"
        }
    }
}

/// One saved login: change it, copy it, or delete it.
private struct LoginDetail: View {
    let passwords: PasswordStore
    let original: SavedLogin
    let onDelete: () -> Void
    @State private var draft: SavedLogin
    @State private var reveal = false
    @State private var confirmingDelete = false

    init(passwords: PasswordStore, original: SavedLogin, onDelete: @escaping () -> Void) {
        self.passwords = passwords
        self.original = original
        self.onDelete = onDelete
        _draft = State(initialValue: original)
    }

    var body: some View {
        Form {
            Section {
                TextField("Website", text: $draft.host)
                HStack {
                    TextField("User Name", text: $draft.username)
                    copyButton(draft.username, help: "Copy User Name", concealed: false)
                }
                HStack {
                    if reveal {
                        TextField("Password", text: $draft.password).font(.system(.body, design: .monospaced))
                    } else {
                        SecureField("Password", text: $draft.password)
                    }
                    Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                        .help(reveal ? "Hide Password" : "Show Password")
                        .accessibilityLabel(reveal ? "Hide Password" : "Show Password")
                    copyButton(draft.password, help: "Copy Password", concealed: true)
                }
            }
            if draft.title != nil || draft.notes != nil {
                Section("From the import") {
                    if let title = draft.title { LabeledContent("Title", value: title) }
                    if let notes = draft.notes { Text(notes).textSelection(.enabled) }
                }
            }
            Section {
                LabeledContent("Saved", value: original.created.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Changed", value: original.modified.formatted(date: .abbreviated, time: .shortened))
                if let used = original.lastUsed {
                    LabeledContent("Last filled in", value: used.formatted(.relative(presentation: .named)))
                }
            }
            Section {
                HStack {
                    Button("Delete Password…", role: .destructive) { confirmingDelete = true }
                    Spacer()
                    Button("Revert") { draft = original }.disabled(draft == original)
                    Button("Save Changes") { passwords.update(draft) }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft == original || draft.host.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete the password for \(original.username.isEmpty ? original.host : "\(original.username) on \(original.host)")?",
                            isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                passwords.remove(original.id)
                onDelete()
            }
        } message: {
            Text("Infinity Browser won't fill it in anymore. This can't be undone.")
        }
    }

    /// A concealed copy is marked so clipboard managers and Universal Clipboard history skip it.
    private func copyButton(_ text: String, help: String, concealed: Bool) -> some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if concealed { pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) }
        } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }
}
