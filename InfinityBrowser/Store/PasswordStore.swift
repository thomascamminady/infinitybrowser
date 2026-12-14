import AppKit
import CanvasCore
import CryptoKit
import LocalAuthentication
import Observation
import Security

/// Saved passwords, shared by every window.
///
/// They live in Passwords.vault in the data folder, encrypted with AES-GCM. The key is a random
/// 256-bit key kept in your login keychain, so the file alone is useless. Filling in or showing a
/// password asks for Touch ID or your Mac password first (`passwords.requireAuthentication`).
///
/// Nothing is read until a page with a sign-in form needs it: reading the key can make macOS ask
/// whether this (unsigned) app may use its keychain item, and that shouldn't happen at launch.
@MainActor
@Observable
final class PasswordStore {
    private(set) var vault = PasswordVault()
    private(set) var state: State = .notLoaded
    /// The Passwords window shows passwords only after you authenticate there.
    private(set) var isWindowUnlocked = false

    enum State: Equatable {
        case notLoaded
        case ready
        /// The vault exists but can't be opened; it is left untouched.
        case failed(String)
    }

    @ObservationIgnored let fileURL: URL
    @ObservationIgnored private let keySource: KeySource
    @ObservationIgnored private let settings: ConfigStore
    @ObservationIgnored private let isTesting: Bool
    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var unlockedUntil: Date?
    @ObservationIgnored private var loading: Task<Bool, Never>?
    @ObservationIgnored private let writer = SaveQueue()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    enum KeySource {
        case keychain(service: String)
        /// Tests and runs on a scratch data folder keep the key in that folder, away from your keychain.
        case file(URL)
    }

    var config: AppConfig.Passwords { settings.config.passwords }

    init(environment: AppEnvironment, settings: ConfigStore) {
        fileURL = environment.dataDirectory.appendingPathComponent("Passwords.vault")
        self.settings = settings
        isTesting = environment.isTesting
        if environment.keepsPasswordKeyInDataFolder {
            keySource = .file(environment.dataDirectory.appendingPathComponent("PasswordKey"))
        } else {
            keySource = .keychain(service: (Bundle.main.bundleIdentifier ?? "io.github.thomascamminady.InfinityBrowser") + ".passwords")
        }
        // Lock when the Mac sleeps or the screen locks.
        let lock: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.lock() } }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: lock))
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: lock))
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: lock))
    }

    // MARK: Loading

    /// Opens the vault the first time it's needed. False if it exists but can't be opened.
    func ready() async -> Bool {
        switch state {
        case .ready: return true
        case .failed: return false
        case .notLoaded: break
        }
        if let loading { return await loading.value }
        let task = Task { await load() }
        loading = task
        let result = await task.value
        loading = nil
        return result
    }

    /// Tries again after a failure (Passwords window ▸ Try Again).
    func retry() async -> Bool {
        if case .failed = state { state = .notLoaded }
        return await ready()
    }

    private func load() async -> Bool {
        let fileURL = fileURL
        let keySource = keySource
        let outcome: Result<(PasswordVault, SymmetricKey?), LoadError> = await Task.detached(priority: .userInitiated) {
            let data = try? Data(contentsOf: fileURL)
            let key: SymmetricKey?
            do {
                key = try Self.readKey(keySource)
            } catch {
                return .failure(.keyUnreadable(error.localizedDescription))
            }
            guard let data else { return .success((PasswordVault(), key)) }
            guard let key else { return .failure(.keyMissing) }
            do {
                return .success((try VaultSealing.open(data, key: key), key))
            } catch {
                return .failure(.unreadable)
            }
        }.value
        switch outcome {
        case let .success((vault, key)):
            self.vault = vault
            self.key = key
            state = .ready
            return true
        case let .failure(error):
            state = .failed(error.message)
            return false
        }
    }

    private enum LoadError: Error {
        case keyUnreadable(String), keyMissing, unreadable

        var message: String {
            switch self {
            case let .keyUnreadable(reason):
                "The key for your saved passwords couldn't be read from the keychain (\(reason)). If macOS asked whether Infinity Browser may use it, choose Always Allow and try again."
            case .keyMissing:
                "Passwords.vault is there, but its key is missing from your keychain, so it can't be opened. The file is left as it is."
            case .unreadable:
                "Passwords.vault couldn't be opened with the key in your keychain. The file is left as it is."
            }
        }
    }

    // MARK: Reading

    /// Logins to offer on a page with this host (call `ready()` first).
    func logins(for host: String) -> [SavedLogin] { state == .ready ? vault.logins(for: host) : [] }

    func offer(host: String, username: String, password: String) -> PasswordVault.SaveOffer {
        state == .ready ? vault.offer(host: host, username: username, password: password) : .nothing
    }

    // MARK: Changing

    @discardableResult
    func save(host: String, username: String, password: String) -> SavedLogin? {
        guard state == .ready else { return nil }
        let login = vault.save(host: host, username: username, password: password)
        persist()
        return login
    }

    func update(_ login: SavedLogin) {
        guard state == .ready else { return }
        vault.update(login)
        persist()
    }

    func remove(_ id: UUID) {
        guard state == .ready else { return }
        vault.remove(id)
        persist()
    }

    func markUsed(_ id: UUID) {
        guard state == .ready else { return }
        vault.markUsed(id)
        persist()
    }

    func neverSave(on host: String) {
        guard state == .ready else { return }
        vault.neverSave(on: host)
        persist()
    }

    func allowSaving(on host: String) {
        guard state == .ready else { return }
        vault.neverSave.remove(host)
        persist()
    }

    func importCSV(_ text: String) throws -> PasswordVault.ImportResult {
        guard state == .ready else { throw ImportFailure.locked }
        let (rows, skipped) = try PasswordCSV.parse(text)
        let result = vault.importLogins(rows, skipped: skipped)
        persist()
        return result
    }

    enum ImportFailure: Error { case locked }

    func exportCSV() -> String { PasswordCSV.export(vault.logins) }

    /// Seals and writes the vault, creating the key the first time.
    private func persist() {
        do {
            if key == nil {
                let fresh = SymmetricKey(size: .bits256)
                try Self.storeKey(fresh, keySource)
                key = fresh
            }
            guard let key else { return }
            writer.write(try VaultSealing.seal(vault, key: key), to: fileURL, synchronously: true)
        } catch {
            NSLog("Infinity Browser: couldn't save passwords: \(error)")
        }
    }

    // MARK: Authentication

    /// Touch ID or the Mac password, unless you authenticated in the last `stayUnlockedSeconds`.
    /// `reason` completes "Infinity Browser is trying to …".
    func authenticate(reason: String) async -> Bool {
        guard config.requireAuthentication, !isTesting else { return true }
        if let unlockedUntil, unlockedUntil > Date() { return true }
        let context = LAContext()
        context.localizedFallbackTitle = "Use Password…"
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
        if config.stayUnlockedSeconds > 0 { unlockedUntil = Date().addingTimeInterval(config.stayUnlockedSeconds) }
        return true
    }

    func unlockWindow() async {
        guard await ready() else { return }
        if await authenticate(reason: "show your saved passwords") { isWindowUnlocked = true }
    }

    func lock() {
        unlockedUntil = nil
        isWindowUnlocked = false
    }

    // MARK: Key

    nonisolated private static let keyAccount = "vault-key"

    nonisolated private static func readKey(_ source: KeySource) throws -> SymmetricKey? {
        switch source {
        case let .file(url):
            return (try? Data(contentsOf: url)).map(SymmetricKey.init(data:))
        case let .keychain(service):
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
            return SymmetricKey(data: data)
        }
    }

    nonisolated private static func storeKey(_ key: SymmetricKey, _ source: KeySource) throws {
        let data = key.withUnsafeBytes { Data($0) }
        switch source {
        case let .file(url):
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        case let .keychain(service):
            let item: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount,
                kSecAttrLabel as String: "Infinity Browser Passwords",
                kSecAttrDescription as String: "Key for the passwords saved in Infinity Browser",
                kSecValueData as String: data,
            ]
            let status = SecItemAdd(item as CFDictionary, nil)
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
    }

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)" }
    }
}
