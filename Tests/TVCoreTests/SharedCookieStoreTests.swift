import Foundation
import Testing
@testable import TVCore

/// A shared cookie replaces the account's own cookie for its platform (shared-first), for every
/// drive the accounts file carries. UC shares its TV token on the same record, and Quark its
/// mobile ticket, so the account's own second credential is replaced too.
@Test func sharedCookieWinsOverAccountCookie() {
    var accounts = CloudDriveAccounts()
    accounts.quarkCookie = "__pus=account"
    accounts.quarkServiceTicket = "quark-ticket-account"
    accounts.ucCookie = "__pus=uc-account"
    accounts.ucToken = "uc-token-account"
    accounts.baiduCookie = "BDUSS=account"
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared"),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared"),
        SharedCookieRecord(platform: .baidu, cookie: "BDUSS=shared"),
        SharedCookieRecord(platform: .yidong, cookie: "yidong-shared"),
    ])
    let effective = store.effectiveAccounts(accounts)
    #expect(effective.quarkCookie == "__pus=shared")
    #expect(effective.quarkServiceTicket == "quark-ticket-shared")
    #expect(effective.ucCookie == "__pus=uc-shared")
    #expect(effective.ucToken == "uc-token-shared")
    #expect(effective.baiduCookie == "BDUSS=shared")
    #expect(effective.yidongCookie == "yidong-shared")
}

/// Sharing off is multi-account mode: the accounts pass through untouched, cookie and second
/// credential alike.
@Test func sharingOffLeavesAccountsAlone() {
    var accounts = CloudDriveAccounts()
    accounts.quarkCookie = "__pus=account"
    accounts.quarkServiceTicket = "quark-ticket-account"
    accounts.ucCookie = "__pus=uc-account"
    accounts.ucToken = "uc-token-account"
    let store = SharedCookieStore(sharingEnabled: false, records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared"),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared"),
    ])
    let effective = store.effectiveAccounts(accounts)
    #expect(effective.quarkCookie == "__pus=account")
    #expect(effective.quarkServiceTicket == "quark-ticket-account")
    #expect(effective.ucCookie == "__pus=uc-account")
    #expect(effective.ucToken == "uc-token-account")
    #expect(store.cookie(for: .quark) == nil)
    #expect(store.quarkTicket() == nil)
    #expect(store.ucToken() == nil)
}

/// A disabled record is ignored for its platform, while other platforms still share.
@Test func disabledRecordIsIgnored() {
    var accounts = CloudDriveAccounts()
    accounts.quarkCookie = "__pus=account"
    accounts.quarkServiceTicket = "quark-ticket-account"
    accounts.ucCookie = "__pus=uc-account"
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared", enabled: false),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared"),
    ])
    let effective = store.effectiveAccounts(accounts)
    #expect(effective.quarkCookie == "__pus=account")
    #expect(effective.quarkServiceTicket == "quark-ticket-account")
    #expect(effective.ucCookie == "__pus=uc-shared")
}

/// A disabled UC record falls back for both its cookie and its TV token.
@Test func disabledUcRecordFallsBackForCookieAndToken() {
    var accounts = CloudDriveAccounts()
    accounts.ucCookie = "__pus=uc-account"
    accounts.ucToken = "uc-token-account"
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared", enabled: false),
    ])
    let effective = store.effectiveAccounts(accounts)
    #expect(effective.ucCookie == "__pus=uc-account")
    #expect(effective.ucToken == "uc-token-account")
    #expect(store.ucToken() == nil)
}

/// The Quark mobile ticket is shared-first with its cookie, and a shared cookie without a
/// saved ticket never pairs with the account's ticket: the ticket belongs to the cookie.
@Test func quarkTicketSharedWithCookie() {
    var accounts = CloudDriveAccounts()
    accounts.quarkCookie = "__pus=account"
    accounts.quarkServiceTicket = "quark-ticket-account"
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared"),
    ])
    let effective = store.effectiveAccounts(accounts)
    #expect(effective.quarkCookie == "__pus=shared")
    #expect(effective.quarkServiceTicket == "quark-ticket-shared")
    #expect(store.quarkTicket() == "quark-ticket-shared")
    // A shared cookie with no saved ticket clears the ticket instead of pairing with the
    // account's ticket, which belongs to the account's cookie.
    let noTicket = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared"),
    ])
    #expect(noTicket.effectiveAccounts(accounts).quarkCookie == "__pus=shared")
    #expect(noTicket.effectiveAccounts(accounts).quarkServiceTicket == nil)
    #expect(noTicket.quarkTicket() == nil)
    // A disabled record falls back for both.
    let disabled = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared", enabled: false),
    ])
    #expect(disabled.effectiveAccounts(accounts).quarkCookie == "__pus=account")
    #expect(disabled.effectiveAccounts(accounts).quarkServiceTicket == "quark-ticket-account")
    #expect(disabled.quarkTicket() == nil)
}

/// The file the Node (CatPaw) host is handed: the effective accounts file with the shared
/// values when sharing is on, the accounts file itself when it is off — the same handoff the
/// JAR hosts already use. The file the host reads carries the shared UC token (and the shared
/// Quark ticket), which `shareAccounts` pushes to the bundle on the next request.
@Test func nodeHostReadsEffectiveAccountsFile() throws {
    let storeURL = SharedCookieStore.fileURL
    let sharedURL = CloudDriveAccounts.fileURL.deletingLastPathComponent().appendingPathComponent("accounts-shared.json")
    let previousStore = try? Data(contentsOf: storeURL)
    let previousShared = try? Data(contentsOf: sharedURL)
    defer {
        if let previousStore { try? previousStore.write(to: storeURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: storeURL) }
        if let previousShared { try? previousShared.write(to: sharedURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: sharedURL) }
    }
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared"),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared"),
    ])
    try store.save()
    let url = SharedCookieStore.pluginAccountsFileURL()
    #expect(url.lastPathComponent == "accounts-shared.json")
    let effective = try JSONDecoder().decode(CloudDriveAccounts.self, from: Data(contentsOf: url))
    #expect(effective.quarkCookie == "__pus=shared")
    #expect(effective.quarkServiceTicket == "quark-ticket-shared")
    #expect(effective.ucCookie == "__pus=uc-shared")
    #expect(effective.ucToken == "uc-token-shared")
    // Sharing off: the host is handed the accounts file itself, unchanged.
    try SharedCookieStore(sharingEnabled: false, records: store.records).save()
    #expect(SharedCookieStore.pluginAccountsFileURL() == CloudDriveAccounts.fileURL)
}

private func site(key: String, name: String, api: String, ext: [String: JSONValue]? = nil) -> Site {
    Site(key: key, name: name, type: 3, api: api,
         raw: ext.map { ["ext": .object($0)] } ?? [:])
}

/// Sites are matched to platforms by their key or name, including FTY's drive nicknames
/// (Quark is 夸父, UC is 优汐, Baidu is 嘟嘟) and Bilibili's own site key.
@Test func platformMatchingByName() {
    #expect(SharedCookiePlatform.matching(site: site(key: "builtin.bilibili", name: "Bilibili", api: "bilibili.js")) == .bilibili)
    #expect(SharedCookiePlatform.matching(site: site(key: "quark", name: "夸父", api: "x.js")) == .quark)
    #expect(SharedCookiePlatform.matching(site: site(key: "uc", name: "优汐", api: "x.js")) == .uc)
    #expect(SharedCookiePlatform.matching(site: site(key: "baidu", name: "嘟嘟", api: "x.js")) == .baidu)
    #expect(SharedCookiePlatform.matching(site: site(key: "yidong", name: "移动云盘", api: "x.js")) == .yidong)
    #expect(SharedCookiePlatform.matching(site: site(key: "pan139", name: "139云盘", api: "x.js")) == .yidong)
    #expect(SharedCookiePlatform.matching(site: site(key: "random", name: "Some Source", api: "x.js")) == nil)
    // "uc" inside a longer word is not UC.
    #expect(SharedCookiePlatform.matching(site: site(key: "education", name: "Education", api: "x.js")) == nil)
    #expect(SharedCookiePlatform.matching(site: site(key: "uc_cookie", name: "UC", api: "x.js")) == .uc)
}

/// The ext overlay replaces a script source's own cookie with the shared one (shared-first), but
/// leaves a JAR source's `cookie` alone: the Java host owns that field and serves the effective
/// accounts file for it. 139's field is new, so it is set on every runtime. UC's TV token rides
/// the same way for script sources (`uc_token`); a JAR source's token is left alone too, since
/// the Java host reads it from the effective accounts file.
@Test func extOverlayAppliesToScriptSourcesNotJar() throws {
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared"),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared"),
        SharedCookieRecord(platform: .yidong, cookie: "yidong-shared"),
    ])
    let origin = try #require(URL(string: "https://example.com/sub.json"))
    let script = site(key: "quark", name: "夸父", api: "https://example.com/spider.js",
                      ext: ["cookie": .string("__pus=own")])
    let scriptExt = try #require(store.overlay(script.raw["ext"], for: script).flatMap { $0.object })
    #expect(scriptExt["cookie"]?.string == "__pus=shared")
    let jar = site(key: "quark", name: "夸父", api: "com.example.Spider",
                   ext: ["cookie": .string("__pus=own")])
    let jarExt = try #require(store.overlay(jar.raw["ext"], for: jar).flatMap { $0.object })
    #expect(jarExt["cookie"]?.string == "__pus=own")
    // UC script source: both the cookie and the TV token are replaced with the shared values.
    let ucScript = site(key: "uc", name: "优汐", api: "https://example.com/spider.js",
                        ext: ["uc_cookie": .string("__pus=uc-own"), "uc_token": .string("uc-token-own")])
    let ucScriptExt = try #require(store.overlay(ucScript.raw["ext"], for: ucScript).flatMap { $0.object })
    #expect(ucScriptExt["uc_cookie"]?.string == "__pus=uc-shared")
    #expect(ucScriptExt["uc_token"]?.string == "uc-token-shared")
    // UC JAR source: both fields stay the site's own; the Java host serves the effective
    // accounts file (with the shared token) for them.
    let ucJar = site(key: "uc", name: "优汐", api: "com.example.UcSpider",
                     ext: ["uc_cookie": .string("__pus=uc-own"), "uc_token": .string("uc-token-own")])
    let ucJarExt = try #require(store.overlay(ucJar.raw["ext"], for: ucJar).flatMap { $0.object })
    #expect(ucJarExt["uc_cookie"]?.string == "__pus=uc-own")
    #expect(ucJarExt["uc_token"]?.string == "uc-token-own")
    // The same overlay through `pluginExtension`, which is what the hosts call. `pluginExtension`
    // reads the saved store, so the test store is saved first; whatever was saved before is put
    // back afterwards, so a run on a machine with real shared cookies leaves them alone.
    let storeURL = SharedCookieStore.fileURL
    let previous = try? Data(contentsOf: storeURL)
    defer {
        if let previous { try? previous.write(to: storeURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: storeURL) }
    }
    try store.save()
    let resolved = try #require(try script.pluginExtension(origin: origin).flatMap { $0.object })
    #expect(resolved["cookie"]?.string == "__pus=shared")
    let mobile = site(key: "yidong", name: "移动云盘", api: "com.example.YidongSpider",
                      ext: ["cookie": .string("own-139")])
    let mobileExt = try #require(store.overlay(mobile.raw["ext"], for: mobile).flatMap { $0.object })
    #expect(mobileExt["yidong_cookie"]?.string == "yidong-shared")
    #expect(mobileExt["cookie"]?.string == "own-139")
}

/// The scan reads the cookies subscriptions already carry, one candidate per platform, and skips
/// a platform the vault already shares and a value that is a host loopback URL, not a cookie.
@Test func scanFindsCookiesInSubscriptionExts() {
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared"),
    ])
    let sites: [(site: Site, subscriptionAddress: String)] = [
        (site(key: "quark", name: "夸父", api: "x.js", ext: ["cookie": .string("__pus=from-sub")]), "https://example.com/a.json"),
        (site(key: "uc", name: "优汐", api: "x.js", ext: ["uc_cookie": .string("__pus=uc-own")]), "https://example.com/a.json"),
        (site(key: "baidu", name: "嘟嘟", api: "x.js", ext: ["cookie": .string("http://127.0.0.1:9999/cookie")]), "https://example.com/b.json"),
        (site(key: "bili", name: "哔哩哔哩", api: "x.js", ext: ["cookie": .string("SESSDATA=abc; bili_jct=def")]), "https://example.com/b.json"),
    ]
    let found = store.candidates(from: sites)
    #expect(found.map(\.platform) == [.quark, .bilibili])
    #expect(found.first { $0.platform == .quark }?.cookie == "__pus=from-sub")
    #expect(found.first { $0.platform == .quark }?.sourceSubscriptionId == "https://example.com/a.json")
    // The scan never invents a second credential: a site's ext carries no Quark ticket.
    #expect(found.first { $0.platform == .quark }?.quarkTicket == nil)
    #expect(found.first { $0.platform == .bilibili }?.cookie == "SESSDATA=abc; bili_jct=def")
}

/// The scan brings a UC site's TV token along on its candidate, when the site's ext carries one.
@Test func scanCollectsUcTvToken() {
    let store = SharedCookieStore()
    let sites: [(site: Site, subscriptionAddress: String)] = [
        (site(key: "uc", name: "优汐", api: "x.js", ext: ["uc_cookie": .string("__pus=uc-own"), "uc_token": .string("uc-token-own")]), "https://example.com/a.json"),
    ]
    let found = store.candidates(from: sites)
    #expect(found.count == 1)
    #expect(found.first?.platform == .uc)
    #expect(found.first?.cookie == "__pus=uc-own")
    #expect(found.first?.ucToken == "uc-token-own")
}

/// The store round-trips through JSON, and an accounts file saved before `yidongCookie` existed
/// still loads (the field stays nil).
@Test func sharedStoreAndAccountsRoundTrip() throws {
    let store = SharedCookieStore(records: [
        SharedCookieRecord(platform: .quark, cookie: "__pus=shared", quarkTicket: "quark-ticket-shared"),
        SharedCookieRecord(platform: .uc, cookie: "__pus=uc-shared", ucToken: "uc-token-shared"),
        SharedCookieRecord(platform: .yidong, cookie: "yidong-shared", sourceSubscriptionId: "https://example.com/a.json"),
    ])
    let decoded = try JSONDecoder().decode(SharedCookieStore.self, from: JSONEncoder().encode(store))
    #expect(decoded == store)
    // A store saved before the UC token was shared still loads, with no token on its UC record.
    let oldStore = try JSONDecoder().decode(SharedCookieStore.self, from: Data(#"{"sharingEnabled":true,"records":[{"id":"00000000-0000-0000-0000-000000000000","platform":"uc","label":"UC","cookie":"__pus=old","updatedAt":0,"enabled":true}]}"#.utf8))
    #expect(oldStore.records.first?.ucToken == nil)
    #expect(oldStore.records.first?.quarkTicket == nil)
    #expect(oldStore.records.first?.cookie == "__pus=old")
    let old = try JSONDecoder().decode(CloudDriveAccounts.self, from: Data(#"{"quarkCookie":"","ucCookie":"","ucToken":"","token":""}"#.utf8))
    #expect(old.yidongCookie == nil)
    #expect(old.baiduCookie == nil)
}
