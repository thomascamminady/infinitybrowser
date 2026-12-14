import CryptoKit
import Foundation
import Testing
@testable import CanvasCore

@Suite struct LoginSiteTests {
    @Test func hostsAreNormalized() {
        #expect(LoginSite.normalize("WWW.Example.COM.") == "example.com")
        #expect(LoginSite.host(fromAddress: "https://accounts.example.com/login?x=1") == "accounts.example.com")
        #expect(LoginSite.host(fromAddress: "example.com/login") == "example.com")
        #expect(LoginSite.host(fromAddress: "android://abc@com.example.app/") == nil)
        #expect(LoginSite.host(fromAddress: "") == nil)
    }

    @Test func sitesStopAtPublicSuffixes() {
        #expect(LoginSite.site(of: "accounts.google.com") == "google.com")
        #expect(LoginSite.site(of: "news.bbc.co.uk") == "bbc.co.uk")
        #expect(LoginSite.site(of: "bbc.co.uk") == "bbc.co.uk")
        #expect(LoginSite.site(of: "alice.github.io") == "alice.github.io")
        #expect(LoginSite.site(of: "docs.alice.github.io") == "alice.github.io")
        #expect(LoginSite.site(of: "my-bucket.s3.amazonaws.com") == "my-bucket.s3.amazonaws.com")
        #expect(LoginSite.site(of: "192.168.1.10") == "192.168.1.10")
    }

    @Test func onlySecurePagesGetPasswords() {
        #expect(LoginSite.isSecure(scheme: "https", host: "example.com"))
        #expect(!LoginSite.isSecure(scheme: "http", host: "example.com"))
        #expect(LoginSite.isSecure(scheme: "http", host: "localhost"))
        #expect(LoginSite.isSecure(scheme: "http", host: "127.0.0.1"))
        #expect(!LoginSite.isSecure(scheme: "file", host: ""))
    }
}

@Suite struct PasswordVaultTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func loginsForAPageComeFromItsSiteExactHostFirst() {
        var vault = PasswordVault()
        vault.save(host: "accounts.example.com", username: "sub", password: "a", now: now)
        vault.save(host: "www.example.com", username: "exact", password: "b", now: now.addingTimeInterval(-60))
        vault.save(host: "alice.github.io", username: "alice", password: "c", now: now)
        vault.save(host: "other.org", username: "x", password: "d", now: now)

        #expect(vault.logins(for: "example.com").map(\.username) == ["exact", "sub"])
        #expect(vault.logins(for: "bob.github.io").isEmpty, "a hosting service's users are separate sites")
        #expect(vault.logins(for: "alice.github.io").map(\.username) == ["alice"])
    }

    @Test func offersFollowWhatIsSaved() {
        var vault = PasswordVault()
        #expect(vault.offer(host: "example.com", username: "me", password: "one") == .save)
        #expect(vault.offer(host: "example.com", username: "me", password: "") == .nothing)
        let saved = vault.save(host: "example.com", username: "me", password: "one", now: now)
        #expect(vault.offer(host: "www.example.com", username: "me", password: "one") == .nothing)
        #expect(vault.offer(host: "example.com", username: "me", password: "two") == .update(saved.id))
        #expect(vault.offer(host: "example.com", username: "", password: "one") == .nothing, "the password step of a saved sign-in")
        #expect(vault.offer(host: "example.com", username: "you", password: "two") == .save)

        vault.neverSave(on: "www.nope.com")
        #expect(vault.offer(host: "nope.com", username: "me", password: "x") == .nothing)
        vault.save(host: "nope.com", username: "me", password: "x", now: now)
        #expect(!vault.neverSave.contains("nope.com"), "saving anyway takes the site off the never list")
    }

    @Test func savingTheSameUserNameReplacesThePassword() {
        var vault = PasswordVault()
        let first = vault.save(host: "example.com", username: "me", password: "one", now: now)
        let second = vault.save(host: "example.com", username: "me", password: "two", now: now.addingTimeInterval(10))
        #expect(vault.logins.count == 1)
        #expect(first.id == second.id)
        #expect(vault.logins[0].password == "two")
        #expect(vault.logins[0].created == now)
    }

    @Test func importsAddUpdateAndSkip() {
        var vault = PasswordVault()
        vault.save(host: "example.com", username: "me", password: "old", now: now)
        vault.save(host: "same.com", username: "me", password: "same", now: now)
        let result = vault.importLogins([
            ImportedLogin(address: "https://example.com/login", username: "me", password: "new"),
            ImportedLogin(address: "https://same.com", username: "me", password: "same"),
            ImportedLogin(address: "https://fresh.com", username: "you", password: "pw", title: "Fresh"),
            ImportedLogin(address: "", username: "x", password: "y"),
        ], skipped: 2, now: now)
        #expect(result.added == 1)
        #expect(result.updated == 1)
        #expect(result.unchanged == 1)
        #expect(result.skipped == 3)
        #expect(vault.logins(for: "example.com").first?.password == "new")
        #expect(vault.logins(for: "fresh.com").first?.title == "Fresh")
    }
}

@Suite struct PasswordCSVTests {
    @Test func readsApplePasswords() throws {
        let csv = "Title,URL,Username,Password,Notes,OTPAuth\r\nExample,https://example.com/,me@example.com,\"p,a\"\"ss\",\"two\nlines\",\r\n"
        let (logins, skipped) = try PasswordCSV.parse(csv)
        #expect(skipped == 0)
        #expect(logins == [ImportedLogin(address: "https://example.com/", username: "me@example.com", password: "p,a\"ss",
                                         title: "Example", notes: "two\nlines")])
    }

    @Test func readsChromeFirefoxAndOnePassword() throws {
        let chrome = "\u{FEFF}name,url,username,password,note\nsite,https://a.com/,u,p,\n"
        #expect(try PasswordCSV.parse(chrome).logins.first?.address == "https://a.com/")
        let firefox = "\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\"\n\"https://b.com\",\"u\",\"p\",,\"https://b.com\",\"{1}\"\n"
        #expect(try PasswordCSV.parse(firefox).logins.first?.username == "u")
        let onePassword = "Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes\nC,c.com,u,p,,false,false,,\n"
        #expect(try PasswordCSV.parse(onePassword).logins.first?.address == "c.com")
    }

    @Test func readsBitwardenAndSkipsItsNotes() throws {
        let csv = """
        folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp
        ,,login,Site,,,0,https://d.com,u,p,
        ,,note,Secret note,text,,0,,,,
        ,,login,Android,,,0,androidapp://com.example,u,p,
        """
        let (logins, skipped) = try PasswordCSV.parse(csv)
        #expect(logins.map(\.address) == ["https://d.com"])
        #expect(skipped == 2)
    }

    @Test func rejectsFilesItCannotRead() {
        #expect(throws: PasswordCSV.Failure.empty) { _ = try PasswordCSV.parse("") }
        #expect(throws: PasswordCSV.Failure.unrecognizedColumns(["a", "b"])) { _ = try PasswordCSV.parse("a,b\n1,2\n") }
    }

    @Test func exportsWhatItImports() throws {
        let logins = [SavedLogin(host: "example.com", username: "me", password: "p,\"q\"", created: Date(), notes: "n")]
        let (back, _) = try PasswordCSV.parse(PasswordCSV.export(logins))
        #expect(back.count == 1)
        #expect(back[0].password == "p,\"q\"")
        #expect(LoginSite.host(fromAddress: back[0].address) == "example.com")
        #expect(back[0].notes == "n")
    }
}

@Suite struct StrongPasswordTests {
    @Test func looksLikeSafaris() {
        for _ in 0 ..< 200 {
            let password = StrongPassword.make()
            let groups = password.split(separator: "-")
            #expect(groups.count == 3)
            #expect(groups.allSatisfy { $0.count == 6 })
            let capitals = password.filter { $0.isUppercase }.count
            let hasDigit = password.contains { $0.isNumber }
            let hasLookAlike = password.contains { "lo01".contains($0) }
            #expect(capitals == 1)
            #expect(hasDigit)
            #expect(!hasLookAlike)
        }
    }
}

@Suite struct VaultSealingTests {
    @Test func opensWithItsKeyOnly() throws {
        var vault = PasswordVault()
        vault.save(host: "example.com", username: "me", password: "secret", now: Date(timeIntervalSince1970: 1_800_000_000))
        vault.neverSave(on: "nope.com")
        let key = SymmetricKey(size: .bits256)
        let data = try VaultSealing.seal(vault, key: key)
        #expect(String(decoding: data, as: UTF8.self).contains("secret") == false)
        #expect(try VaultSealing.open(data, key: key) == vault)
        #expect(throws: VaultSealing.Failure.wrongKey) { _ = try VaultSealing.open(data, key: SymmetricKey(size: .bits256)) }
        #expect(throws: VaultSealing.Failure.notAVault) { _ = try VaultSealing.open(Data("{}".utf8), key: key) }
    }
}
