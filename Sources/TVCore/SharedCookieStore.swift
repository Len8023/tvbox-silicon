import Foundation

/// The platforms a cookie can be shared for. A platform's cookie is saved once in the shared store
/// and every subscription that uses that platform reads the same value, so the viewer signs in once
/// instead of once per subscription (ReelFlow's "cross-subscription shared Cookie").
public enum SharedCookiePlatform: String, CaseIterable, Codable, Sendable, Identifiable {
    case quark, uc, baidu, yidong, bilibili

    public var id: String { rawValue }

    /// The key the app's cloud-drive accounts file (`CloudDriveAccounts`) and the `Cloud-drive` JSON
    /// the plugins read use for this platform. Bilibili keeps its own account (`BilibiliAccount`).
    public var accountKey: String? {
        switch self {
        case .quark: "quarkCookie"
        case .uc: "ucCookie"
        case .baidu: "baiduCookie"
        case .yidong: "yidongCookie"
        case .bilibili: nil
        }
    }

    public var displayName: String {
        switch self {
        case .quark: L10n.text("Quark")
        case .uc: "UC"
        case .baidu: L10n.text("Baidu Netdisk")
        case .yidong: L10n.text("China Mobile Cloud")
        case .bilibili: L10n.text("Bilibili")
        }
    }

    /// The ext fields a subscription site of this platform carries its cookie in. Used both to
    /// collect cookies from subscriptions and to fill a site's ext for script (JavaScript/Python)
    /// sources. The Java host owns `cookie`/`uc_cookie`/`token` for JAR sources (it rewrites them
    /// to loopback URLs that serve the effective accounts file), so the overlay never sets those
    /// fields on a JAR site; `yidong_cookie` is new and no host rewrites it.
    public var extCookieFields: [String] {
        switch self {
        case .quark: ["cookie"]
        case .uc: ["uc_cookie"]
        case .baidu: ["cookie"]
        case .yidong: ["yidong_cookie", "cookie"]
        case .bilibili: ["cookie"]
        }
    }

    /// The ext field a script source carries this platform's second credential in, if any. UC's
    /// TV token rides here for script sources; JAR sites get it from the effective accounts file
    /// instead, so the overlay never sets it on a JAR site. No other platform has a second
    /// credential. No in-tree spider reads `uc_token` today; it is the delivery field for
    /// spiders and bundles that do, and the JAR and Node runtimes read the token from the
    /// accounts file.
    public var extTokenField: String? {
        switch self {
        case .uc: "uc_token"
        case .quark, .baidu, .yidong, .bilibili: nil
        }
    }

    /// Which platform a subscription site belongs to, for the scan and the ext overlay. FTY drive
    /// lines name their drive (Quark is 夸父, UC is 优汐, Baidu is 嘟嘟); a site whose key or name
    /// names no known platform matches nothing. This is a heuristic: a site the matcher misses
    /// simply keeps its own cookie, and the vault still lets the viewer add its platform by hand.
    public static func matching(site: Site) -> SharedCookiePlatform? {
        if site.isBilibili { return .bilibili }
        let haystack = (site.key + " " + site.name).lowercased()
        if containsAny(haystack, ["bilibili", "哔哩", "b站"]) { return .bilibili }
        if containsAny(haystack, ["quark", "夸克", "夸父"]) { return .quark }
        if containsWord(haystack, "uc") || haystack.contains("优汐") { return .uc }
        if containsAny(haystack, ["baidu", "百度", "嘟嘟"]) { return .baidu }
        if containsAny(haystack, ["yidong", "移动", "139", "chinamobile", "cmcc"]) { return .yidong }
        return nil
    }

    /// The cookie fields that prove a pasted cookie is the platform's login cookie at all.
    /// Saving without them silently shares a half credential every source then rejects,
    /// so the vault editor refuses and the subscription scan skips such values.
    public var requiredCookieFields: [String] {
        switch self {
        case .quark, .uc: ["__pus"]
        case .baidu: ["BDUSS"]
        case .yidong: ["authorization / orches-c-token"]
        case .bilibili: ["SESSDATA"]
        }
    }

    /// Whether a cookie carries this platform's required login fields with non-empty
    /// values. China Mobile also accepts the authorization/jsessionid forms some
    /// sign-ins produce instead of `orches-c-token` (MarcoMovie's flexible check).
    public func isCompleteCookie(_ cookie: String) -> Bool {
        let fields = Self.cookieFields(cookie)
        if self == .yidong {
            // Cookie names arrive in either case (`authorization` from the current
            // phone sign-in, `ORCHES-C-TOKEN` from older ones).
            let names = Set(fields.keys.map { $0.lowercased() })
            return ["orches-c-token", "authorization", "jsessionid"].contains { names.contains($0) }
        }
        return requiredCookieFields.allSatisfy { fields[$0]?.isEmpty == false }
    }

    /// Optional companion fields whose absence still plays on some sources but breaks
    /// others; the vault surfaces these as warnings instead of refusing the save.
    public var companionCookieFields: [String] {
        switch self {
        case .quark, .uc: ["__puus"]
        case .baidu: ["STOKEN"]
        case .yidong: []
        case .bilibili: ["bili_jct", "DedeUserID"]
        }
    }

    public func missingCompanionFields(_ cookie: String) -> [String] {
        let fields = Self.cookieFields(cookie)
        return companionCookieFields.filter { fields[$0]?.isEmpty != false }
    }

    static func cookieFields(_ cookie: String) -> [String: String] {
        var fields: [String: String] = [:]
        for part in cookie.split(separator: ";") {
            let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = piece.firstIndex(of: "=") else { continue }
            let name = String(piece[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(piece[piece.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !value.isEmpty { fields[name] = value }
        }
        return fields
    }

    private static func containsAny(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    /// Whether `word` appears as its own word: the characters beside the match must not be ASCII
    /// letters or digits, so "uc" in "education" does not match but "uc" in "uc_cookie" or "优汐uc" does.
    static func containsWord(_ text: String, _ word: String) -> Bool {
        var start = text.startIndex
        while let range = text.range(of: word, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            let asciiWord: (Character) -> Bool = { $0.isASCII && ($0.isLetter || $0.isNumber) }
            if !(before.map(asciiWord) ?? false) && !(after.map(asciiWord) ?? false) { return true }
            start = range.upperBound
        }
        return false
    }
}

/// One platform's shared cookie: saved once, used by every subscription on that platform.
/// UC also shares its TV token (`ucToken`, for UC original-quality playback) on the same record,
/// and Quark also shares its mobile ticket (`quarkTicket`, the second half FTY needs with the
/// cookie) on its record.
public struct SharedCookieRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var platform: SharedCookiePlatform
    /// Shown in the vault; defaults to the platform name.
    public var label: String
    public var cookie: String
    /// UC only: the TV token shared alongside the cookie. Nil for other platforms and for
    /// records saved before the token was shared (old saves decode with no token).
    public var ucToken: String?
    /// Quark only: the mobile ticket shared alongside the cookie. Nil for other platforms
    /// and for records saved before the ticket was shared (old saves decode with no ticket).
    /// The ticket belongs to the cookie: a different cookie needs its own ticket, which is
    /// why filling a shared Quark cookie also fills (or clears) the ticket with it.
    public var quarkTicket: String?
    public var updatedAt: Date
    public var enabled: Bool
    /// The subscription address the cookie was collected from, when the scan found it.
    public var sourceSubscriptionId: String?
    public init(id: UUID = UUID(), platform: SharedCookiePlatform, label: String? = nil, cookie: String,
                ucToken: String? = nil, quarkTicket: String? = nil,
                updatedAt: Date = Date(), enabled: Bool = true, sourceSubscriptionId: String? = nil) {
        self.id = id; self.platform = platform; self.label = label ?? platform.displayName
        self.cookie = cookie; self.ucToken = ucToken; self.quarkTicket = quarkTicket; self.updatedAt = updatedAt; self.enabled = enabled
        self.sourceSubscriptionId = sourceSubscriptionId
    }
}

/// The shared cookie library, kept beside the cloud-drive accounts and never included in
/// subscription exports. Shared-first: when sharing is on and a platform has an enabled record,
/// that record's cookie is what plugins and the app's own drive clients use for the platform,
/// in place of the subscription's or the account's own cookie.
public struct SharedCookieStore: Codable, Equatable, Sendable {
    /// The master switch. Off, every subscription keeps its own cookie (multi-account mode); the
    /// records stay saved, only as candidates for quick fill.
    public var sharingEnabled: Bool
    public var records: [SharedCookieRecord]
    public init(sharingEnabled: Bool = true, records: [SharedCookieRecord] = []) {
        self.sharingEnabled = sharingEnabled; self.records = records
    }

    /// The enabled record's cookie for a platform, when sharing is on; nil otherwise.
    public func cookie(for platform: SharedCookiePlatform) -> String? {
        guard sharingEnabled else { return nil }
        return records.first { $0.platform == platform && $0.enabled }?.cookie
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
    /// The shared cookie for a platform, from the saved store; nil when sharing is off or the
    /// platform has no enabled record.
    public static func cookie(for platform: SharedCookiePlatform) -> String? {
        ((try? load()) ?? Self()).cookie(for: platform)
    }
    /// The shared UC TV token, from the enabled UC record, when sharing is on; nil otherwise.
    /// The record's token is shared-first together with its cookie: disabling the record or
    /// turning sharing off falls both back to the account's own values.
    public func ucToken() -> String? {
        guard sharingEnabled else { return nil }
        return records.first { $0.platform == .uc && $0.enabled }?.ucToken
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
    }
    /// The shared UC TV token, from the saved store.
    public static func ucToken() -> String? {
        ((try? load()) ?? Self()).ucToken()
    }
    /// The shared Quark mobile ticket, from the enabled Quark record, when sharing is on;
    /// nil otherwise. The record's ticket is shared-first together with its cookie:
    /// disabling the record or turning sharing off falls both back to the account's own values.
    public func quarkTicket() -> String? {
        guard sharingEnabled else { return nil }
        return records.first { $0.platform == .quark && $0.enabled }?.quarkTicket
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
    }
    /// The shared Quark mobile ticket, from the saved store.
    public static func quarkTicket() -> String? {
        ((try? load()) ?? Self()).quarkTicket()
    }
    public func record(for platform: SharedCookiePlatform) -> SharedCookieRecord? {
        records.first { $0.platform == platform }
    }
    /// "Quark, UC" style summary for the Settings row; "Not Set" when nothing is shared.
    public var summary: String {
        let names = SharedCookiePlatform.allCases.compactMap { cookie(for: $0) == nil ? nil : $0.displayName }
        return names.isEmpty ? L10n.text("Not Set") : names.joined(separator: ", ")
    }
    public static var summary: String { ((try? load()) ?? Self()).summary }

    // MARK: - Persistence

    /// Kept beside the cloud-drive accounts, with the same protection: never in subscription exports.
    public static var fileURL: URL {
        #if os(tvOS)
        // tvOS only permits Caches; `load` restores a purged copy from user defaults.
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
        return base.appendingPathComponent("com.tvbox.yingxia/SharedCookies/shared_cookies.json")
    }
    public static func load() throws -> Self {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: fileURL))
        }
        #if os(tvOS)
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let store = try? JSONDecoder().decode(Self.self, from: data) {
            try store.save()
            return store
        }
        #endif
        return Self()
    }
    public func save() throws {
        let folder = Self.fileURL.deletingLastPathComponent()
        let data = try JSONEncoder().encode(self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: Self.fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.fileURL.path)
        #if os(tvOS)
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        #endif
    }
    /// Changes whenever the saved store does; empty when nothing is saved.
    public static var revision: String {
        _ = try? load()
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return "" }
        return String(PluginChecksum.sha256(data).prefix(12))
    }
    #if os(tvOS)
    private static let defaultsKey = "sharedCookieStore"
    #endif

    // MARK: - Effective accounts (shared-first)

    /// The cloud-drive accounts with the shared cookies overlaid, shared-first: a platform with an
    /// enabled shared record uses that record's cookie instead of the account's own. UC shares its
    /// TV token too: the same record's token replaces the account's `ucToken`, which is what the
    /// JAR plugins read from the effective accounts file (`Cloud-drive` JSON) for UC
    /// original-quality playback. Quark shares its mobile ticket the same way: the same record's
    /// ticket replaces the account's `quarkServiceTicket`, the second half FTY needs with the
    /// cookie. A disabled record or sharing off leaves both values of a platform alone.
    public func effectiveAccounts(_ accounts: CloudDriveAccounts) -> CloudDriveAccounts {
        var effective = accounts
        if let cookie = cookie(for: .quark) {
            // The ticket belongs to the cookie's account (`__pus` identity), not to the exact
            // cookie text: a refreshed `__puus` is still the same sign-in. Keep the account's
            // paired ticket when the shared record has none and both cookies are the same
            // account; only a different account clears it. Wiping it unconditionally broke
            // FTY playback for viewers who pasted a cookie into the vault after signing in.
            let sameAccount = Self.quarkAccountIdentity(cookie) != nil
                && Self.quarkAccountIdentity(cookie) == Self.quarkAccountIdentity(accounts.quarkCookie)
            effective.quarkCookie = cookie
            effective.quarkServiceTicket = quarkTicket() ?? (sameAccount ? accounts.quarkServiceTicket : nil)
        }
        if let cookie = cookie(for: .uc) {
            // Same pairing rule as Quark's ticket: the TV token belongs to the cookie's
            // account. Keep the account's token only when the shared cookie is the same
            // sign-in; a different account must not inherit another account's token.
            let sameAccount = Self.quarkAccountIdentity(cookie) != nil
                && Self.quarkAccountIdentity(cookie) == Self.quarkAccountIdentity(accounts.ucCookie)
            effective.ucCookie = cookie
            effective.ucToken = ucToken() ?? (sameAccount ? accounts.ucToken : "")
        }
        if let cookie = cookie(for: .baidu) { effective.baiduCookie = cookie }
        if let cookie = cookie(for: .yidong) { effective.yidongCookie = cookie }
        if let cookie = cookie(for: .bilibili) { effective.bilibiliCookie = cookie }
        return effective
    }

    /// The `__pus` account identity inside a Quark cookie, when present.
    static func quarkAccountIdentity(_ cookie: String) -> String? {
        for part in cookie.split(separator: ";") {
            let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if piece.hasPrefix("__pus=") {
                let value = String(piece.dropFirst("__pus=".count)).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    /// The accounts file the plugin hosts read: the effective accounts (shared-first) when any
    /// shared record is enabled, else the accounts file itself. The Java host reads this file when
    /// it opens a source, so it sees the shared cookies with no Java change: the `Cloud-drive`
    /// JSON, the ext `cookie`/`uc_cookie` loopback URLs and the seeded drive files all carry the
    /// effective values.
    public static func pluginAccountsFileURL() -> URL {
        let store = (try? load()) ?? Self()
        guard store.sharingEnabled, store.records.contains(where: { $0.enabled }) else { return CloudDriveAccounts.fileURL }
        let accounts = store.effectiveAccounts((try? CloudDriveAccounts.load()) ?? CloudDriveAccounts())
        do {
            let data = try JSONEncoder().encode(accounts)
            let url = CloudDriveAccounts.fileURL.deletingLastPathComponent().appendingPathComponent("accounts-shared.json")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch {
            Diagnostics.shared.record(.warning, "cloud.shared", "could not write the shared accounts file; using the accounts file")
            return CloudDriveAccounts.fileURL
        }
    }

    /// Restarts plugin sessions so a changed shared cookie takes effect (the same restart saving
    /// cloud-drive accounts does). On iPhone, iPad and Apple TV the session key already carries
    /// the shared revision, so a changed cookie opens a fresh session on the next request.
    public static func reloadPluginSessions() async {
        #if os(macOS)
        await LocalJarHost.shared.reloadCloudAccounts()
        await EmbeddedJarHost.shared.reloadCloudAccounts()
        #endif
    }

    // MARK: - Ext overlay

    /// Fills a site's ext with the shared cookie for its platform, shared-first (an existing value
    /// is replaced). Only for script sources: the Java host owns the `cookie`/`uc_cookie` fields of
    /// JAR sites (it rewrites them to loopback URLs serving the effective accounts file), so the
    /// overlay leaves JAR sites alone for those fields and the effective file delivers them there.
    /// UC's TV token rides the same way for script sources (`uc_token`); JAR sites get it from the
    /// effective accounts file instead. `yidong_cookie` is new and no host rewrites it, so it is
    /// set on every runtime.
    public func overlay(_ ext: JSONValue?, for site: Site) -> JSONValue? {
        guard let ext, var fields = ext.object else { return ext }
        guard let platform = SharedCookiePlatform.matching(site: site),
              let cookie = cookie(for: platform) else { return ext }
        if platform == .yidong {
            fields["yidong_cookie"] = .string(cookie)
        } else if site.runtime != .jar {
            fields[platform.extCookieFields[0]] = .string(cookie)
            if let tokenField = platform.extTokenField, let token = ucToken() {
                fields[tokenField] = .string(token)
            }
        }
        return .object(fields)
    }
    /// The overlay against the saved store.
    public static func overlay(_ ext: JSONValue?, for site: Site) -> JSONValue? {
        ((try? load()) ?? Self()).overlay(ext, for: site)
    }

    // MARK: - Collection from subscriptions

    /// Cookies found in subscriptions' own site exts, one candidate per platform that has no enabled
    /// shared record yet (ReelFlow's "scan from other subscriptions"). A site whose ext holds a
    /// loopback URL instead of a cookie is skipped: that value came from the host, not the subscription.
    /// A UC site's TV token (`uc_token` in the same ext) is brought along on its candidate.
    public func candidates(from sites: [(site: Site, subscriptionAddress: String)]) -> [SharedCookieRecord] {
        var found: [SharedCookiePlatform: SharedCookieRecord] = [:]
        for (site, address) in sites {
            guard let platform = SharedCookiePlatform.matching(site: site),
                  found[platform] == nil, cookie(for: platform) == nil,
                  let cookie = Self.cookie(in: site), platform.isCompleteCookie(cookie) else { continue }
            var record = SharedCookieRecord(platform: platform,
                                            label: site.name.isEmpty ? nil : site.name,
                                            cookie: cookie,
                                            sourceSubscriptionId: address)
            if platform == .uc {
                let token = Self.extFields(of: site)["uc_token"]?.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let token, !token.isEmpty, !token.hasPrefix("http://127.0.0.1") {
                    record.ucToken = token
                }
            }
            found[platform] = record
        }
        return SharedCookiePlatform.allCases.compactMap { found[$0] }
    }
    /// The candidates against the saved store.
    public static func candidates(from sites: [(site: Site, subscriptionAddress: String)]) -> [SharedCookieRecord] {
        ((try? load()) ?? Self()).candidates(from: sites)
    }

    /// The cookie a site's own ext carries for its platform, if any.
    static func cookie(in site: Site) -> String? {
        guard let platform = SharedCookiePlatform.matching(site: site) else { return nil }
        let fields = extFields(of: site)
        for field in platform.extCookieFields {
            guard let value = fields[field]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, !value.hasPrefix("http://127.0.0.1") else { continue }
            return value
        }
        return nil
    }

    /// A site's ext as an object: its own object, or a JSON string parsed as one.
    static func extFields(of site: Site) -> [String: JSONValue] {
        guard let ext = site.raw["ext"] else { return [:] }
        if let object = ext.object { return object }
        if let text = ext.string, text.trimmingCharacters(in: .whitespaces).hasPrefix("{"),
           let data = text.data(using: .utf8),
           let object = try? JSONDecoder().decode([String: JSONValue].self, from: data) { return object }
        return [:]
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// CI trigger: rebuild IPA with Quark shared-cookie fix (7aa3c03).

// CI retry 2026-12-17 evening: dock inset + UC/Baidu/Yidong/Bilibili cookie checks.

// CI retry: Yidong phone sign-in + cookie backup build.

// CI retry 2: runner capacity.

// CI retry 3: runner capacity (2026-12-17 21:0x CST).
