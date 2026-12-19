import GlassTubeKit
import SwiftUI

/// Settings, in the same pages as on Apple TV: Account, Home & Feeds, Personalization, Player,
/// SponsorBlock & DeArrow, Interface, Playback Check and About. The TV-only ones (display mode, video codec,
/// end cards, the remote's Up button, the Settings PIN) are left out.
/// With `selection`, the list of a split view: a row selects its page, shown beside the list.
/// Without, each row pushes its page.
struct PhoneSettingsView: View {
    var selection: Binding<SettingsPage?>?
    @Environment(AuthService.self) private var auth

    var body: some View {
        if let selection {
            List(selection: selection) { sections }
                .navigationTitle("Settings")
        } else {
            List { sections }
                .navigationTitle("Settings")
        }
    }

    @ViewBuilder private var sections: some View {
        Section { row(.account) }
        Section {
            ForEach([SettingsPage.homeAndFeeds, .personalization, .player, .sponsorBlock, .interface], id: \.self) {
                row($0)
            }
        }
        Section {
            row(.playbackCheck)
            row(.about)
        }
    }

    @ViewBuilder private func row(_ page: SettingsPage) -> some View {
        if selection != nil {
            NavigationLink(value: page) { label(page) }
        } else {
            NavigationLink {
                page.destination
            } label: {
                label(page)
            }
        }
    }

    @ViewBuilder private func label(_ page: SettingsPage) -> some View {
        switch page {
        case .account:
            Label {
                VStack(alignment: .leading) {
                    Text(
                        auth.isSignedIn
                            ? auth.accountName ?? String(localized: "Account") : String(localized: "Account"))
                    if !auth.isSignedIn {
                        Text("Not signed in").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: AppSymbol.personCircle)
            }
        case .homeAndFeeds: Label("Home & Feeds", systemImage: AppSymbol.home)
        case .personalization: Label("Personalization", systemImage: AppSymbol.sparkles)
        case .player: Label("Player", systemImage: AppSymbol.tvPlay)
        case .sponsorBlock: Label("SponsorBlock & DeArrow", systemImage: AppSymbol.skipSegment)
        case .interface: Label("Interface", systemImage: AppSymbol.appearance)
        case .playbackCheck: Label("Playback Check", systemImage: AppSymbol.playbackCheck)
        case .about: Label("About", systemImage: AppSymbol.info)
        }
    }
}

/// A page of Settings.
enum SettingsPage: Hashable {
    case account, homeAndFeeds, personalization, player, sponsorBlock, interface, playbackCheck, about

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .account: AccountSettings()
        case .homeAndFeeds: HomeAndFeedsSettings()
        case .personalization: PersonalizationSettings()
        case .player: PlayerSettings()
        case .sponsorBlock: SponsorBlockSettings()
        case .interface: InterfaceSettings()
        case .playbackCheck: PlaybackCheckSettings()
        case .about: AboutSettings()
        }
    }
}

/// The Settings tab: pages pushed over the list in a narrow window; in a wide one, the list
/// beside the page it selects, as in the Settings app.
struct SettingsTab: View {
    /// The tab's pushed pages (`PhoneRoute`); a page's own links push over them.
    @Binding var path: [PhoneRoute]
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var page: SettingsPage? = .account
    /// The list stays beside the page, also in portrait.
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        if sizeClass == .regular {
            NavigationSplitView(columnVisibility: $columns) {
                PhoneSettingsView(selection: $page)
            } detail: {
                NavigationStack(path: $path) {
                    (page ?? .account).destination.phoneRoutes($path)
                }
                .id(page)
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: page) { path = [] }
        } else {
            NavigationStack(path: $path) {
                PhoneSettingsView().phoneRoutes($path)
            }
        }
    }
}

// MARK: - Account

private struct AccountSettings: View {
    @Environment(AuthService.self) private var auth
    @State private var showsSignIn = false
    @State private var confirmsSignOut = false

    var body: some View {
        Form {
            if auth.isSignedIn {
                Section {
                    HStack(spacing: 14) {
                        ChannelAvatar(url: auth.accountAvatarURL, size: 56)
                        Text(auth.accountName ?? String(localized: "Unknown")).font(.headline)
                    }
                    NavigationLink {
                        ChannelSwitcher()
                    } label: {
                        // Choosing a channel also makes it the account's name.
                        LabeledContent("Channel", value: auth.activeChannel?.name ?? auth.accountName ?? "")
                    }
                }
                Section {
                    Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                        .confirmationDialog(
                            "Sign out of \(auth.accountName ?? String(localized: "your account"))?",
                            isPresented: $confirmsSignOut, titleVisibility: .visible
                        ) {
                            Button("Sign Out", role: .destructive) { auth.signOut() }
                        }
                }
            } else {
                Section {
                    Button("Sign in with Google") { showsSignIn = true }
                } footer: {
                    Text(
                        "Signed in, Home and Library add your YouTube subscriptions and playlists. History, suggestions and Recap work without an account."
                    )
                }
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsSignIn) { PhoneSignInView() }
        // The channels aren't kept across launches: without them the Channel row is empty.
        .task(id: auth.isSignedIn) { await auth.loadChannelsIfNeeded() }
    }
}

/// The account's channels (brand accounts), to choose the one GlassTube acts as.
private struct ChannelSwitcher: View {
    @Environment(AuthService.self) private var auth
    @State private var isLoading = false

    var body: some View {
        List(auth.channels.filter(\.isPrimary) + auth.channels.filter { !$0.isPrimary }) { channel in
            Button {
                auth.selectChannel(channel)
            } label: {
                HStack(spacing: 12) {
                    ChannelAvatar(url: channel.avatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.name)
                        if channel.isPrimary {
                            Text("Primary account").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if channel.pageId == auth.activePageId {
                        Image(systemName: AppSymbol.checkmark).foregroundStyle(.tint)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if auth.channels.isEmpty {
                if isLoading {
                    ProgressView()
                } else {
                    ContentUnavailableView(
                        "No Channels", systemImage: AppSymbol.channel,
                        description: Text("Could not load the channels of this account."))
                }
            }
        }
        .navigationTitle("Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: auth.isSignedIn) {
            isLoading = true
            await auth.loadChannelsIfNeeded()
            isLoading = false
        }
    }
}

// MARK: - Interface

private struct InterfaceSettings: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Picker("Theme", selection: $store.settings.themeName) {
                ForEach(AppSettings.ThemeName.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
            }
            Picker("Accent Color", selection: $store.settings.accentColor) {
                ForEach(AppSettings.AccentColorChoice.allCases, id: \.self) { choice in
                    Label {
                        Text(choice.displayName)
                    } icon: {
                        choice.swatch
                    }.tag(choice)
                }
            }
            Toggle("Compact Thumbnails", isOn: $store.settings.compactThumbnails)
        }
        .navigationTitle("Interface")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Playback Check

/// Whether YouTube's streams reach this network, as on Apple TV.
private struct PlaybackCheckSettings: View {
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @State private var model = PlaybackCheckModel()

    var body: some View {
        Form {
            Section {
                Button {
                    model.runNetworkCheck(api: api, signedIn: auth.accessToken != nil)
                } label: {
                    LabeledContent {
                        if model.network == .running { ProgressView() }
                    } label: {
                        Label(
                            model.network == .idle ? "Check YouTube" : "Check Again",
                            systemImage: AppSymbol.playbackCheck)
                    }
                }
                .disabled(model.network == .running)
                if case .done(let findings) = model.network {
                    ForEach(findings) { FindingRow(finding: $0) }
                }
            } header: {
                Text("YouTube on This Network")
            }
        }
        .navigationTitle("Playback Check")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct FindingRow: View {
    let finding: PlaybackCheck.Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(LocalizedStringKey(finding.title)) {
                HStack(spacing: 8) {
                    Text(finding.value)
                    if let symbol { Image(systemName: symbol).foregroundStyle(color) }
                }
            }
            if let detail = finding.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var symbol: String? {
        switch finding.status {
        case .info: nil
        case .ok: AppSymbol.checkPassed
        case .notice: AppSymbol.warning
        case .problem: AppSymbol.checkFailed
        case .notChecked: AppSymbol.checkSkipped
        }
    }

    private var color: Color {
        switch finding.status {
        case .info, .notChecked: .secondary
        case .ok: .green
        case .notice: .yellow
        case .problem: .red
        }
    }
}

// MARK: - About

private struct AboutSettings: View {
    @Environment(SettingsStore.self) private var store
    @State private var confirmsReset = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: appVersion)
                // GlassTube's own source code, which the GPL-3.0 asks to offer; the footer credits SmartTube,
                // and NOTICE and the README link the original project.
                if let url = URL(string: "https://github.com/Radiomyme/GlassTube") {
                    Link(destination: url) { Label("View on GitHub", systemImage: AppSymbol.sourceCode) }
                }
            } footer: {
                Text("GlassTube is a modified version of SmartTube, free software under the GPL-3.0 licence.")
            }
            Section {
                Button("Reset All Settings", role: .destructive) { confirmsReset = true }
                    .confirmationDialog("Reset all settings?", isPresented: $confirmsReset, titleVisibility: .visible) {
                        Button("Reset All Settings", role: .destructive) { store.reset() }
                    } message: {
                        Text("This also removes your lists of excluded and blocked channels.")
                    }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appVersion: String {
        let info = Bundle.main
        let version = info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = info.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }
}
