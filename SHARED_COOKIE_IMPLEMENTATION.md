# Shared Cookie — implementation report

Cross-subscription shared Cookie for Yingxia (映匣 TVBox), modelled on ReelFlow's
"跨订阅共享 Cookie": a platform's cookie is saved once in a shared store and applies to
every subscription using that platform. Shared-first (共享优先): when sharing is on and a
platform has an enabled shared record, the shared cookie replaces the subscription's or
the account's own cookie for that platform. When sharing is off, every subscription keeps
its own cookie (multi-account mode).

**UC shares its TV token too** (change of 2026-12-13, per the viewer): the UC record holds
both the UC cookie and the UC TV token, and both win shared-first over the account's own
values — in the effective accounts file, the script ext overlay, and the native account
layer. Disabling the UC record or turning sharing off falls both back to the account's own.

**CatPaw/Node takes the shared UC token too** (change of 2026-12-13, per the viewer): the
iOS/tvOS Node host now reads the effective accounts file, like the JAR hosts, and both
Node hosts push the shared UC token to a bundle's config center on an optional route (see
below). **Quark shares its mobile ticket too, and the vault has manual Cookie/Token fill**
(change of 2026-12-13, per the viewer): the Quark record holds its mobile ticket alongside
its cookie, and the cloud-drive accounts page can save a pasted cookie (+ token/ticket)
straight into the shared library.

## Status

Implemented in the working tree at `~/workspace/tvbox-silicon`. **Not built or tested on
this Linux VM** — iOS needs macOS/Xcode; no `swift build`, `xcodebuild`, or repo build/test
script was run here. The parent builds via GitHub Actions. Before that build, pull from the
remote first (`AGENTS.md`: never build/release from a stale tree — `git fetch origin` and
bring `main` up to date). Do not push, build an IPA, or upload from this tree.

## Files created

- `Sources/TVCore/SharedCookieStore.swift` — `SharedCookiePlatform`, `SharedCookieRecord`
  (UC records also carry `ucToken`, the TV token, and Quark records also carry `quarkTicket`,
  the mobile ticket — both optional, so old saves still decode), `SharedCookieStore`
  (store, resolver, ext overlay, scan).
- `App/SharedCookieVaultView.swift` — the Shared Cookie Vault UI, the editor sheet (with a
  UC TV token field for UC and a Quark mobile ticket field for Quark), and the scan sheet.
- `Tests/TVCoreTests/SharedCookieStoreTests.swift` — Swift Testing tests (see below).
- `Runtime/NodeHost/main.mjs` and `Runtime/ScriptHost/host.mjs` — `shareAccounts` /
  `shareCatPawAccounts` push the shared UC TV token to a CatPaw bundle's config center on an
  optional route (kept in step with each other; see "CatPaw/Node" below).

## Files modified

| File | Change |
|---|---|
| `Sources/TVCore/CloudDriveAccounts.swift` | Added `yidongCookie: String?` (optional, older saves still decode); added `loadEffective()` / `applyingSharedCookies()` (shared-first overlay). |
| `Sources/TVCore/Models.swift` | `Site.pluginExtension(origin:)` now applies `SharedCookieStore.overlay` to the resolved ext (non-built-in sites only). This is the single choke point all four hosts read (EmbeddedJarHost, LocalJarHost, EmbeddedPythonHost, ScriptRuntime), so every subscription benefits at once. The merge fingerprint in `SubscriptionMerge` reads `pluginExtension` too, so a changed shared cookie re-keys the merge consistently. |
| `Sources/TVCore/Bilibili.swift` | Added `BilibiliAccount.effectiveCookie` (shared Bilibili cookie when enabled, else the account cookie) and `effectivelySignedIn`. |
| `Sources/TVCore/CloudSources.swift` | `SourceAccounts.cookie("bilibili")` and `signedIn("bilibili")` now use the effective cookie — this feeds the built-in Bilibili site's ext. |
| `Sources/TVCore/BilibiliAPI.swift` | `account` returns a copy whose cookie is the effective cookie (API calls, CSRF, sign-in state). |
| `Sources/TVCore/BilibiliLiveChat.swift` | `connect()` signs with the effective cookie (dead `account` variable removed). |
| `App/SitesView.swift` | `bilibiliLogin` state, the onAppear reload check, and the sign-in banner now use the effective cookie / `effectivelySignedIn`. |
| `Sources/TVCore/EmbeddedJarHost.swift` | `cloudAccounts` now points at `SharedCookieStore.pluginAccountsFileURL()`; iOS/tvOS session key is `CloudDriveAccounts.revision + SharedCookieStore.revision`, so a changed shared cookie opens a fresh session. |
| `Sources/TVCore/EmbeddedNodeHost.swift` | `cloudAccounts` now points at `SharedCookieStore.pluginAccountsFileURL()` too (was the raw accounts file): the CatPaw/Node host reads the effective accounts, so a shared cookie — and the shared UC token — reaches a bundle through `shareAccounts`. No restart is needed: `shareAccounts` runs on every request and re-reads the file whenever its mtime changes, pushing only values whose digest changed. |
| `Sources/TVCore/LocalJarHost.swift` | `cloudAccounts` now points at `SharedCookieStore.pluginAccountsFileURL()` (macOS). |
| `Runtime/NodeHost/main.mjs`, `Runtime/ScriptHost/host.mjs` | `sharedSignIns` appends the UC TV token as an optional share (`ucToken`, route per layout, digest-tracked separately from the UC cookie). A bundle without that address refuses it and the cookie shares still pass; the token is only pushed again when it changes. Routes follow the cookie addresses by analogy (see "CatPaw/Node" below). |
| `Sources/TVCore/QuarkFiles.swift`, `BaiduFiles.swift` | Native drive clients now use `CloudDriveAccounts.loadEffective()` (shared-first for Cloud Files browsing). |
| `App/SettingsView.swift` | "Shared Cookie Vault" row (symbol `key.fill`, teal) with a live summary in the Accounts section of both `FormSettingsView` (iOS/macOS) and `TVSettingsView` (tvOS); both onAppear blocks refresh the summary. |
| `App/CloudDriveView.swift` (macOS) | "Fill from Shared" buttons beside the Quark / UC / Baidu manual-paste fields, shown only when a shared record exists for that platform. Quark fill also fills the shared mobile ticket (and clears the account's ticket when the shared record has none — a ticket belongs to its cookie). UC fill also fills the UC TV token from the shared record, when it has one. "Save to Shared" buttons beside the same three fields, shown when the pasted field is non-empty, save the pasted cookie (and the UC token / Quark ticket, when its field has one) straight into the shared library. |
| `Sources/TVCore/Resources/{en,zh-Hans,zh-Hant,ja}.lproj/Localizable.strings` | 24 new keys in each of the four files (verified: all keys used by the new code present in all four, no duplicates). |

## Shared-first precedence (exact)

1. **Global switch off** (`sharingEnabled == false`) → every resolver returns nil; all
   subscriptions and accounts keep their own cookies. Records stay saved, only as
   quick-fill candidates.
2. **Global switch on, no enabled record for the platform** → own cookie (unchanged
   behaviour).
3. **Global switch on, enabled record exists** → the shared cookie wins, everywhere:
   - **JAR plugins**: the hosts hand the JVM the *effective* accounts file
     (`accounts-shared.json`, written next to `accounts.json` when any record is enabled,
     else the accounts file itself). The Java `CloudDriveBridge` reads it, so the
     `Cloud-drive` JSON, the ext `cookie`/`uc_cookie` loopback URLs, and the seeded
     `.quark`/`.uc`/`.baidu` drive files all carry the shared values. No Java change.
   - **CatPaw/Node bundles**: the Node hosts read the same effective accounts file
     (iOS/tvOS `EmbeddedNodeHost` switched to it; macOS `LocalJarHost` already passed it),
     and `shareAccounts` / `shareCatPawAccounts` push its values to the bundle's config
     center. The shared UC TV token is pushed the same way, as an optional share
     (`ucToken`, per-layout route, digest-tracked separately from the UC cookie): a bundle
     without that address refuses it and the cookie shares still pass. A changed shared
     cookie or token is pushed on the next request — no restart, since the hosts re-read
     the file whenever its mtime changes and only push values whose digest changed.
   - **Script plugins (JavaScript/Python)**: `Site.pluginExtension` overlays the shared
     cookie into the site's ext (`cookie` for Quark/Baidu/Bilibili, `uc_cookie` for UC).
     JAR sites are deliberately *not* overlaid for those fields — the Java host owns them
     (see above) — except `yidong_cookie`, which no host rewrites and is set on every
     runtime. UC's TV token rides the same way for script sources (`uc_token` ext field);
     JAR sites get it from the effective accounts file instead. No in-tree spider reads
     `uc_token` today; it is the delivery field for spiders and bundles that do.
   - **Native drive clients**: `QuarkFiles` / `BaiduFiles` read `loadEffective()`.
   - **Bilibili app features**: `BilibiliAccount.effectiveCookie` (API, live chat, site
     page, built-in site ext via `SourceAccounts`).
4. **Per-record switch off** → that platform falls back to its own cookie (for UC, its
   own cookie *and* its own TV token; for Quark, its own cookie *and* its own mobile
   ticket); other platforms still share.
5. **UC TV token is shared too**: the UC record's `ucToken` replaces the account's
   `ucToken` wherever the UC cookie is overlaid — the effective accounts file
   (`accounts-shared.json`, read by the JAR plugins as the `Cloud-drive` JSON and by the
   Node hosts for `shareAccounts`), the script ext overlay (`uc_token`), and the native
   account layer (`loadEffective()` / `applyingSharedCookies()`). A disabled UC record or
   sharing off falls both values back to the account's own.
6. **Quark mobile ticket is shared too, paired with its cookie**: the Quark record's
   `quarkTicket` replaces the account's `quarkServiceTicket` in the effective accounts
   file. A shared cookie with no saved ticket clears the ticket instead of pairing with
   the account's ticket, which belongs to the account's cookie — the same rule the
   "Fill from Shared" button applies. A disabled Quark record or sharing off falls both
   values back to the account's own. The ticket is not carried in any site ext and is not
   collected by the scan; it only travels through the accounts file (JAR host, Node hosts
   read it but push only cookies plus the UC token — there is no Quark-ticket route in
   either host).

## How each platform is keyed / matched

`SharedCookiePlatform` (`.quark`, `.uc`, `.baidu`, `.yidong`, `.bilibili`) is the key.
Account-file keys (`CloudDriveAccounts` / `Cloud-drive` JSON): Quark `quarkCookie` +
`quarkServiceTicket` (the mobile ticket, shared on the same record), UC `ucCookie` +
`ucToken` (the TV token, shared on the same record), Baidu `baiduCookie`,
移动 `yidongCookie` (new), Bilibili none — it keeps its own `BilibiliAccount` file.

Second credential per platform: UC has the TV token, Quark has the mobile ticket; Baidu,
移动 and Bilibili have none — their whole sign-in lives inside the cookie string (Baidu's
BDUSS/STOKEN, Bilibili's SESSDATA/bili_jct/DedeUserID), so those editors keep only the
Cookie field and no separate token is invented for them.

Site→platform matching (`SharedCookiePlatform.matching(site:)`, key or name, checked in
this order): Bilibili first via `site.isBilibili` (`key == "builtin.bilibili"`) or
`bilibili`/`哔哩`/`b站`; then Quark (`quark`/`夸克`/`夸父`); then UC (word-boundary
`"uc"` — `"education"` does not match, `"uc_cookie"` and `"优汐uc"` do — or `优汐`);
then Baidu (`baidu`/`百度`/`嘟嘟`); then 移动 (`yidong`/`移动`/`139`/`chinamobile`/
`cmcc`). A site matching nothing keeps its own cookie; the vault still lets the viewer
add its platform by hand.

- **Bilibili**: matched by the built-in site key `builtin.bilibili` (or name keywords).
  Delivery is through the account layer, not the subscription ext: the built-in site's
  ext comes from `SourceAccounts.cookie("bilibili")`, and all Bilibili API/live-chat/site
  code reads `BilibiliAccount.effectiveCookie`. Third-party Bilibili script sites get the
  shared cookie via the ext overlay (`cookie` field).
- **移动 (139 / China Mobile Cloud)**: the app had **no support for this drive anywhere**
  before this change — new platform. Delivery is via the new `yidongCookie` key in the
  Cloud-drive accounts JSON (plugins read it from there) and via the `yidong_cookie` ext
  field, set on every runtime (JAR and script). There is no native client for it yet.

## Persistence

`shared_cookies.json` at `com.tvbox.yingxia/SharedCookies/shared_cookies.json`
(Application Support; tvOS: Caches + a UserDefaults backup, same pattern as
`CloudDriveAccounts`/`BilibiliAccount`). Directory 0700, file 0600. **On-device only:
never included in subscription exports or backups** (stated in the Vault footer and the
editor footnote). A `revision` (SHA-256 prefix of the file) feeds the iOS/tvOS plugin
session key; on macOS, saving restarts both plugin hosts (same restart saving
cloud-drive accounts does).

## UI

- **Entry point**: Settings → Accounts → "Shared Cookie Vault" (iOS/macOS form row and
  tvOS row, both showing a live summary such as "Quark, UC" or "Not Set").
- **Vault** (`App/SharedCookieVaultView.swift`, built on the existing `SettingsPage` /
  `SettingsGroup` / `SettingsRow` blocks): global "Share Cookies Across Subscriptions"
  toggle on top with the shared-first / on-device-only footer; one row per platform with
  label + saved date or "Not Set" (a UC row with a saved token also shows a "UC TV Token"
  tag), a per-record enable toggle, and Edit/Add; "Scan Subscriptions for Cookies" button
  at the bottom.
- **Editor sheet**: platform, label, SecureField cookie, Save/Cancel, Delete (when
  editing). UC has a second SecureField for the TV token, Quark has a second SecureField
  for the mobile ticket; Baidu, 移动 and Bilibili keep only the Cookie field. UC's footnote
  reads "Both the UC cookie and the UC TV token are shared. The token plays UC in original
  quality on subscriptions without premium."; Quark's reads "The Quark cookie and its
  mobile ticket are shared together. The ticket belongs to the cookie; a different cookie
  needs its own ticket."; Bilibili footnote (SESSDATA, bili_jct, DedeUserID). The vault row
  subtitle shows a "UC TV Token" tag (UC with a saved token) or a "Mobile Ticket" tag
  (Quark with a saved ticket).
- **Fill from shared library**: Cloud Drive Accounts (macOS) manual-paste area — "Fill
  from Shared" buttons beside the Quark, UC, and Baidu fields. UC fill writes both the
  cookie and the TV token into the accounts when the shared record has a token; Quark fill
  writes the cookie and the shared mobile ticket (or clears the account's ticket when the
  shared record has none).
- **Manual fill into the shared library**: the same macOS manual-paste area has a "Save to
  Shared" button beside the Quark, UC, and Baidu fields (shown when the pasted field is
  non-empty). It saves the pasted cookie — and the UC token / Quark ticket, when its field
  has one — straight into the shared library for that platform (replacing any existing
  record for the platform), so a cookie pasted once is shared everywhere without QR login
  or scanning. Only the shared library is written; the account fields still need "Save
  Accounts" to persist as the account's own values. iPhone, iPad and Apple TV have no
  manual-paste fields on the accounts page, so manual entry there is the vault editor
  itself (Add/Edit a platform, paste, Save); 移动 and Bilibili have no manual field on
  the accounts page either, so they are vault-only on every platform.

## Collection (scan)

"Scan Subscriptions for Cookies" reads the enabled subscriptions' sites (`Store.documents`
+ `Store.subscriptions`) and offers one candidate per platform that has no enabled shared
record yet, taking the cookie from the site's own ext (object ext, or a JSON-string ext).
Skipped: platforms already shared, and values that are host loopback URLs
(`http://127.0.0.1…`) rather than cookies. A UC site's TV token (`uc_token` in the same
ext) is brought along on its candidate. The scan never invents a Quark ticket: no site ext
carries one, so a Quark candidate has no ticket — paste it by hand in the editor or save it
from the accounts page. Importing replaces any existing record for
that platform and records the source subscription address.

## Tests

`Tests/TVCoreTests/SharedCookieStoreTests.swift` (Swift Testing, `@testable import TVCore`):

- shared-first overlay for all four drives, **including the UC TV token and the Quark
  mobile ticket**: the shared UC record's token replaces the account's `ucToken` in the
  effective accounts, and the shared Quark record's ticket replaces the account's
  `quarkServiceTicket`; a disabled record falls back for both values of its platform;
- sharing-off passthrough (multi-account mode) for cookie and second credential alike;
- disabled record ignored, other platforms still share;
- the Quark ticket is paired with its cookie: a shared cookie with no saved ticket clears
  the ticket instead of pairing with the account's ticket;
- the Node host handoff: `pluginAccountsFileURL()` returns the effective accounts file
  (`accounts-shared.json`) with the shared UC token and Quark ticket in it when sharing is
  on, and the accounts file itself when sharing is off (the written files are restored
  afterwards, like the `pluginExtension` test);
- manual entry round-trip: a record with cookie + second credential (UC token, Quark
  ticket) round-trips through JSON; a platform without a second credential (Baidu, 移动,
  Bilibili) keeps only the cookie; a store saved before either second credential existed
  still loads with neither;
- platform matching by name, including FTY nicknames (夸父/优汐/嘟嘟, 139/移动）,
  `builtin.bilibili`, and the `"education"` ≠ UC word-boundary case;
- ext overlay on script vs JAR sites (JAR `cookie` untouched; `yidong_cookie` set on
  every runtime), including through `pluginExtension` — the test saves the store to disk
  for that one assertion and restores whatever was saved before in `defer`, so a run on
  a machine with real shared cookies leaves them alone;
- scan candidates (skips already-shared platforms and loopback URLs), including a UC
  candidate carrying its TV token from the site's `uc_token` ext field; the scan never
  invents a Quark ticket (no site ext carries one);
- store JSON round-trip (store is `Equatable`), old accounts JSON without
  `yidongCookie` still decodes, and a store saved before the UC token or the Quark ticket
  existed still loads with neither on its records.

**Not run on this VM** (no Swift toolchain for iOS targets here); run `swift test` /
the Xcode test plan on macOS or in CI. The two `.mjs` hosts were parse-checked only
(`node --check`, both pass); their behaviour needs a real bundle run.

## CatPaw/Node — what is now delivered, and what is still best-effort

- **File gap: closed.** The iOS/tvOS Node host (`EmbeddedNodeHost`) now reads the effective
  accounts file, like the JAR hosts; the macOS host (`LocalJarHost` → `ScriptHost/host.mjs`)
  already did. When sharing is on and any record is enabled, the file the Node hosts read
  is `accounts-shared.json` with the shared cookies — including the shared UC token and the
  shared Quark ticket — and `shareAccounts` / `shareCatPawAccounts` push its cookie values
  to the bundle's config center. When sharing is off or nothing is shared, the hosts read
  the accounts file itself, exactly as before.
- **UC token push: best-effort route.** The token is pushed as an optional share on
  `PUT /website/api/credential/uc/token` as `{value}` (wexfnw layout) or
  `PUT /website/uc/token` as `{token}` (douer layout), digest-tracked separately from the
  UC cookie and retried only when the token changes. No in-tree bundle defines a
  token-setting address — bundles today obtain the token through their own QR sign-in
  (`CatPawSignIn`, provider `ucToken`) — so these routes follow the cookie addresses by
  analogy and **need a real bundle run to confirm**. If a bundle has no such address, the
  push is refused and skipped: the cookie shares are unaffected, and the bundle keeps
  getting its token from its own sign-in. A wrong guess costs one refused loopback PUT per
  request at most, and only while a shared UC token is saved.
- **Quark ticket: accounts file only.** The ticket travels in the effective accounts file
  (the JAR host reads it from there); neither Node host pushes it, because no ticket route
  exists in either host and no in-tree bundle defines one. A CatPaw bundle gets the shared
  Quark cookie through `shareAccounts`; its ticket, if it needs one, still comes from its
  own sign-in.
- **Reload:** none needed for Node. `shareAccounts` runs on every request and re-reads the
  accounts file whenever its mtime changes, pushing only values whose digest changed — so
  a changed shared cookie or token reaches a running bundle on the next request. (The JAR
  hosts instead restart the plugin process on save; the vault and the accounts page both
  call `reloadPluginSessions()` for them.)

## What could not be verified here

- The iOS/macOS/tvOS build was **not run** (no Xcode on this VM). The code was reviewed
  statically instead: all new/modified call sites were checked against the actual
  signatures in the tree (`SettingsPage`/`SettingsGroup`/`SettingsRow`/`settingsButton`/
  `settingsSwitch`, `Site` memberwise init, `Subscription.sites`, `Store.documents`,
  `SubscriptionMerge.fingerprint` reading `pluginExtension`, `reloadCloudAccounts`
  sync/async forms, `Diagnostics.shared.record` signature, two-parameter `onChange`,
  `SharedCookieRecord`'s new initialiser parameter with its default, the `saveToShared`
  helper's placement inside the macOS `CloudDriveView`).
  One real bug was caught and fixed in review: the `pluginExtension` test assertion read
  the disk-backed store, not the in-memory one.
- Runtime behaviour on device (vault navigation, plugin sessions picking up the effective
  accounts file, JAR spiders reading `yidongCookie`, the UC token reaching a UC TV
  playback path, a CatPaw bundle accepting the token PUT, a Quark source playing with the
  shared ticket) still needs a device/CI run.
- No real cookie, credential, token, or private config is included in these changes
  (test values are obviously fake: `__pus=shared`, `SESSDATA=abc`). App version, bundle
  id, and release metadata were not touched.
