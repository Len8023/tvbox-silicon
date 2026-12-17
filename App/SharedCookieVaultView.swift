import SwiftUI
import TVCore

/// The shared cookie library: one cookie per platform, used by every subscription on that platform,
/// so the viewer signs in once instead of once per subscription. Shared-first: a saved, enabled
/// record replaces the subscription's or the account's own cookie for its platform. Off, every
/// subscription keeps its own cookie (multi-account mode) and the records stay only as quick-fill
/// candidates. Shared cookies are included in account backups; a backup file therefore contains sign-in cookies and must be kept private.
struct SharedCookieVaultView: View {
    @Environment(Store.self) private var store
    @State private var vault = (try? SharedCookieStore.load()) ?? SharedCookieStore()
    @State private var editing: SharedCookieRecord?
    @State private var adding: SharedCookiePlatform?
    @State private var scanning = false
    @State private var candidates: [SharedCookieRecord] = []
    @State private var notice: String?
    @State private var error: String?
    @State private var saving = false
    @State private var phoneSignIn = false

    var body: some View {
        SettingsPage(title: L10n.text("Shared Cookie Vault"), symbol: "key.fill") {
            SettingsGroup(title: L10n.text("Sharing"),
                          footer: L10n.text("On, a saved cookie is used by every subscription on its platform, in place of that subscription's own cookie. Off, every subscription keeps its own cookie. Shared cookies are included when you back up accounts, so keep backup files private: anyone with the file can sign in as you.")) {
                Toggle(isOn: $vault.sharingEnabled) {
                    Text(L10n.text("Share Cookies Across Subscriptions"))
                }
                .settingsSwitch()
                .onChange(of: vault.sharingEnabled) { _ in save() } 
            }
            SettingsGroup(title: L10n.text("Platforms")) {
                ForEach(SharedCookiePlatform.allCases, id: \.self) { platform in
                    let record = vault.record(for: platform)
                    SettingsRow(symbol: symbol(for: platform), tint: tint(for: platform), title: platform.displayName,
                                subtitle: record.map { subtitle(for: $0) } ?? L10n.text("Not Set")) {
                        #if os(iOS)
                        if platform == .yidong {
                            // Phone-number sign-in on China Mobile's own page; the
                            // cookie is captured into the vault automatically.
                            Button(L10n.text("Phone Sign-In")) { phoneSignIn = true }.settingsButton(prominent: record == nil)
                        }
                        #endif
                        if let record {
                            Toggle("", isOn: binding(for: record)).labelsHidden().settingsSwitch()
                            Button(L10n.text("Edit")) { editing = record }.settingsButton()
                        } else {
                            Button(L10n.text("Add")) { adding = platform }.settingsButton(prominent: platform != .yidong)
                        }
                    }
                }
            }
            SettingsGroup(footer: L10n.text("Reads the cookies your subscriptions already carry for these platforms and offers to save the ones the vault doesn't have yet.")) {
                Button(L10n.text("Scan Subscriptions for Cookies")) { scan() }.settingsButton(prominent: true).disabled(scanning)
            }
            if let notice { Label(notice, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green) }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Brand.rose) }
        }
        .task { reload(); await refreshRecords() }
        .sheet(item: $editing) { record in
            SharedCookieEditorView(platform: record.platform, label: record.label, cookie: record.cookie,
                                   ucToken: record.ucToken ?? "", quarkTicket: record.quarkTicket ?? "") { label, cookie, token in
                var updated = record
                updated.label = label; updated.cookie = cookie
                if record.platform == .uc { updated.ucToken = token } else if record.platform == .quark { updated.quarkTicket = token }
                updated.updatedAt = Date()
                if let index = vault.records.firstIndex(where: { $0.id == record.id }) { vault.records[index] = updated }
                editing = nil; save()
            } onDelete: {
                vault.records.removeAll { $0.id == record.id }
                editing = nil; save()
            }
        }
        .sheet(item: $adding) { platform in
            SharedCookieEditorView(platform: platform, label: platform.displayName, cookie: "") { label, cookie, token in
                vault.records.removeAll { $0.platform == platform }
                vault.records.append(SharedCookieRecord(platform: platform, label: label, cookie: cookie,
                                                        ucToken: platform == .uc ? token : nil,
                                                        quarkTicket: platform == .quark ? token : nil))
                adding = nil; save()
            } onDelete: { }
        }
        #if os(iOS)
        .sheet(isPresented: $phoneSignIn) {
            WebSignInView(service: .yidong) {
                reload()
                notice = L10n.text("China Mobile cookie captured and shared.")
                Task { await SharedCookieStore.reloadPluginSessions() }
            }
        }
        #endif
        .sheet(isPresented: $scanning) {
            SharedCookieScanView(candidates: candidates) { candidate in
                vault.records.removeAll { $0.platform == candidate.platform }
                vault.records.append(candidate)
                candidates.removeAll { $0.platform == candidate.platform }
                save()
            }
        }
    }

    /// "Saved · Dec 13, 2026", with a "UC TV Token" tag when the UC record also shares its token
    /// and a "Mobile Ticket" tag when the Quark record also shares its ticket.
    private func subtitle(for record: SharedCookieRecord) -> String {
        var text = L10n.text("Saved") + " · " + record.updatedAt.formatted(date: .abbreviated, time: .omitted)
        if !record.platform.isCompleteCookie(record.cookie) {
            text += " · " + L10n.text("Incomplete Cookie")
        }
        if record.platform == .uc {
            if let token = record.ucToken, !token.isEmpty {
                text += " · " + L10n.text("UC TV Token")
            } else {
                text += " · " + L10n.text("No UC TV Token")
            }
        }
        if record.platform == .quark {
            if let ticket = record.quarkTicket, !ticket.isEmpty {
                text += " · " + L10n.text("Mobile Ticket")
            } else {
                text += " · " + L10n.text("No Mobile Ticket")
            }
        }
        let missing = record.platform.missingCompanionFields(record.cookie)
        if !missing.isEmpty {
            text += " · " + L10n.text("Missing %@", missing.joined(separator: ", "))
        }
        return text
    }

    private func symbol(for platform: SharedCookiePlatform) -> String {
        switch platform {
        case .quark: "icloud.fill"
        case .uc: "externaldrive.fill"
        case .baidu: "cloud.fill"
        case .yidong: "antenna.radiowaves.left.and.right"
        case .bilibili: "play.tv.fill"
        }
    }
    private func tint(for platform: SharedCookiePlatform) -> Color {
        switch platform {
        case .quark: .blue
        case .uc: .orange
        case .baidu: .indigo
        case .yidong: .teal
        case .bilibili: .pink
        }
    }
    private func binding(for record: SharedCookieRecord) -> Binding<Bool> {
        Binding(get: { vault.records.first { $0.id == record.id }?.enabled ?? false },
                set: { on in
                    if let index = vault.records.firstIndex(where: { $0.id == record.id }) {
                        vault.records[index].enabled = on
                        save()
                    }
                })
    }
    private func reload() {
        vault = (try? SharedCookieStore.load()) ?? SharedCookieStore()
    }
    /// A saved Quark cookie goes stale as `__puus` rotates. Validate it and absorb the
    /// rotated session cookie whenever the vault is opened or saved, so sources sharing it
    /// do not keep answering HTTP 401. A rejected cookie is reported, not silently shared.
    /// The other platforms get the same treatment as far as their sign-ins allow: Bilibili
    /// is checked live against its nav endpoint; UC, Baidu and China Mobile have no
    /// refresh endpoint the app already trusts, so their records are checked for the
    /// required login fields and missing companions are surfaced in the row subtitle.
    private func refreshRecords() async {
        guard vault.sharingEnabled else { return }
        if let index = vault.records.firstIndex(where: { $0.platform == .quark && $0.enabled }) {
            do {
                let refreshed = try await CloudDriveQRLogin.refreshQuarkCookie(vault.records[index].cookie)
                if refreshed != vault.records[index].cookie {
                    vault.records[index].cookie = refreshed
                    vault.records[index].updatedAt = Date()
                    try vault.save()
                    await SharedCookieStore.reloadPluginSessions()
                }
                if vault.records[index].quarkTicket?.isEmpty != false {
                    notice = L10n.text("Quark cookie works, but it has no mobile ticket. Some sources also need the ticket from a Quark sign-in.")
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
        if let record = vault.records.first(where: { $0.platform == .bilibili && $0.enabled }),
           record.platform.isCompleteCookie(record.cookie),
           !(await BilibiliAccount.isLiveCookie(record.cookie)) {
            error = L10n.text("The Bilibili cookie is expired. Sign in to Bilibili again.")
        }
    }
    private func save() {
        saving = true; notice = nil; error = nil
        Task {
            defer { saving = false }
            await refreshRecords()
            do {
                try vault.save()
                await SharedCookieStore.reloadPluginSessions()
                if error == nil, notice == nil {
                    notice = L10n.text("Shared cookies saved. Retry the video source.")
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    /// Reads the enabled subscriptions' own site cookies and offers the missing ones for import.
    private func scan() {
        let sites = store.subscriptions.filter(\.enabled).flatMap { entry in
            (store.documents[entry.address]?.sites ?? []).map { (site: $0, subscriptionAddress: entry.address) }
        }
        candidates = SharedCookieStore.candidates(from: sites)
        scanning = true
    }
}

/// Add or edit one platform's shared cookie. `onDelete` is nil when adding. The third value
/// `onSave` reports is the platform's second credential: the UC TV token for UC, the Quark
/// mobile ticket for Quark (nil otherwise, and for platforms with no second credential).
private struct SharedCookieEditorView: View {
    let platform: SharedCookiePlatform
    @State private var label: String
    @State private var cookie: String
    @State private var ucToken: String
    @State private var quarkTicket: String
    let onSave: (String, String, String?) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    init(platform: SharedCookiePlatform, label: String, cookie: String, ucToken: String = "",
         quarkTicket: String = "",
         onSave: @escaping (String, String, String?) -> Void, onDelete: (() -> Void)?) {
        self.platform = platform
        self._label = State(initialValue: label)
        self._cookie = State(initialValue: cookie)
        self._ucToken = State(initialValue: ucToken)
        self._quarkTicket = State(initialValue: quarkTicket)
        self.onSave = onSave; self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(L10n.text("Platform")) { Text(platform.displayName) }
                    TextField(L10n.text("Label"), text: $label)
                    SecureField(L10n.text("Cookie"), text: $cookie)
                    if platform == .uc {
                        SecureField(L10n.text("UC TV Token"), text: $ucToken)
                    }
                    if platform == .quark {
                        SecureField(L10n.text("Quark Mobile Ticket (optional)"), text: $quarkTicket)
                    }
                } footer: {
                    if !cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !platform.isCompleteCookie(cookie) {
                        Text(L10n.text("This cookie is missing %@. Copy the full cookie from the platform's website.",
                                       platform.requiredCookieFields.joined(separator: ", ")))
                            .foregroundStyle(Brand.rose)
                    } else if platform == .uc {
                        Text(L10n.text("Both the UC cookie and the UC TV token are shared. The token plays UC in original quality on subscriptions without premium."))
                    } else if platform == .quark {
                        Text(L10n.text("The Quark cookie and its mobile ticket are shared together. The ticket belongs to the cookie; a different cookie needs its own ticket."))
                    } else if platform == .bilibili {
                        Text(L10n.text("Bilibili's login cookies (SESSDATA, bili_jct, DedeUserID)."))
                    } else {
                        Text(L10n.text("Paste the cookie copied from the platform's website. It is stored only on this device."))
                    }
                }
                if let onDelete {
                    Section { Button(L10n.text("Delete Shared Cookie"), role: .destructive) { onDelete() } }
                }
            }
            .navigationTitle(platform.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("Save")) {
                        let second = (platform == .uc ? ucToken : quarkTicket).trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(label, cookie, (platform == .uc || platform == .quark) && !second.isEmpty ? second : nil)
                    }.disabled(!platform.isCompleteCookie(cookie))
                }
            }
        }
    }
}

/// The cookies the scan found, each with an import button.
private struct SharedCookieScanView: View {
    let candidates: [SharedCookieRecord]
    let onImport: (SharedCookieRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if candidates.isEmpty {
                    Text(L10n.text("No new cookies found in your subscriptions."))
                } else {
                    ForEach(candidates) { candidate in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.platform.displayName).font(.headline)
                                Text(candidate.label).font(.subheadline).foregroundStyle(.secondary)
                                if candidate.platform == .uc, let token = candidate.ucToken, !token.isEmpty {
                                    Text(L10n.text("UC TV Token")).font(.caption).foregroundStyle(.secondary)
                                }
                                if candidate.platform == .quark, let ticket = candidate.quarkTicket, !ticket.isEmpty {
                                    Text(L10n.text("Mobile Ticket")).font(.caption).foregroundStyle(.secondary)
                                }
                                if let source = candidate.sourceSubscriptionId {
                                    Text(source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Button(L10n.text("Import")) { onImport(candidate) }.settingsButton(prominent: true)
                        }
                    }
                }
            }
            .navigationTitle(L10n.text("Scan Subscriptions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("Done")) { dismiss() } } }
        }
    }
}
