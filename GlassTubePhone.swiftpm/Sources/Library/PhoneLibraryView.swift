import GlassTubeKit
import SwiftUI

/// Library: Subscriptions, History, Playlists (with the Current Queue) and Channels, one at a
/// time, as on Apple TV. Signed out, Favorites (in place of Subscriptions) and Channels show the
/// channels starred on the device, and History this device's history.
struct PhoneLibraryView: View {
    enum Section: String, CaseIterable, Identifiable {
        case subscriptions, history, playlists, channels

        var id: Self { self }

        /// Signed out, Subscriptions are this device's favorites.
        func title(signedIn: Bool) -> String {
            switch self {
            case .subscriptions where signedIn: String(localized: "Subscriptions")
            case .subscriptions: String(localized: "Favorites")
            case .history: String(localized: "History")
            case .playlists: String(localized: "Playlists")
            case .channels: String(localized: "Channels")
            }
        }

        var model: LibraryViewModel.Section {
            switch self {
            case .subscriptions: .subscriptions
            case .history: .history
            case .playlists: .playlists
            case .channels: .channels
            }
        }

        var feed: FeedFilter.Feed {
            switch self {
            case .subscriptions: .subscriptions
            case .history: .history
            case .playlists, .channels: .playlists
            }
        }
    }

    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.navigate) private var navigate
    @State private var section: Section = .subscriptions
    @State private var model = LazyModel<LibraryViewModel>()
    @State private var queueCount = 0
    @State private var showsSignIn = false
    /// Channels in as many columns as the width holds; fewer with large text.
    @ScaledMetric(relativeTo: .body) private var channelMinimum: CGFloat = 320
    @State private var width: CGFloat = 0

    private var vm: LibraryViewModel { model { LibraryViewModel(api: api, section: section.model) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sectionChips
                content
            }
            .padding(.vertical, 8)
        }
        .onWidthChange { width = $0 }
        .overlay { status }
        .navigationTitle("Library")
        .refreshable { vm.reload() }
        .refreshCommand { vm.reload() }
        .sheet(isPresented: $showsSignIn) { PhoneSignInView() }
        .onChange(of: section) { _, section in vm.select(section.model) }
        .onChange(of: FeedFilter(store.settings, for: section.feed), initial: true) { _, filter in
            vm.filter = filter
        }
        .onChange(of: store.settings.historyState, initial: true) { _, state in
            vm.updateHistoryEnabled(state == .enabled)
        }
        // A video watched elsewhere (Home, Search) while History shows empty: show it.
        .onChange(of: LocalWatchHistoryStore.shared.entries.first?.video.id) { vm.localHistoryDidChange() }
        .task(id: auth.accessToken) {
            await vm.updateAuthToken(auth.accessToken)
            vm.loadIfNeeded()
        }
        .task(id: section) {
            guard section == .playlists else { return }
            queueCount = await CurrentQueueStore.shared.videos.count
        }
    }

    /// The sections as chips, as on Apple TV; the selected one again reloads it, and scrolls
    /// fully into view (the last ones start past the screen's edge).
    private var sectionChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Section.allCases) { chip in
                        Button(chip.title(signedIn: auth.isSignedIn)) {
                            if section == chip { vm.reload() } else { section = chip }
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        // The selected chip in white, as in Apple Music: red text and fills
                        // stay for progress and the selected tab.
                        .tint(section == chip ? Color.primary : Color(.systemGray5))
                        .foregroundStyle(section == chip ? Color(.systemBackground) : .primary)
                        .accessibilityAddTraits(section == chip ? .isSelected : [])
                        .id(chip)
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .onChange(of: section, initial: true) { _, chip in
                withAnimation { proxy.scrollTo(chip, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if section == .channels {
            let columns = AdaptiveLayout.columns(width: width, minimum: channelMinimum, spacing: 0)
            LazyVGrid(columns: AdaptiveLayout.gridItems(columns, spacing: 0), spacing: 0) {
                ForEach(vm.channels) { channel in
                    VStack(spacing: 0) {
                        Button {
                            navigate(.channel(id: channel.id))
                        } label: {
                            ChannelRow(channel: channel)
                        }
                        .buttonStyle(.plain)
                        .cardHoverEffect()
                        Divider().padding(.leading, 76)
                    }
                }
            }
        } else {
            // The Current Queue is kept on the device: it shows signed out too.
            if showsQueueRow { currentQueueRow }
            // So is Recap, from what this device measured; Clear Watch History keeps it.
            if section == .history { PhoneLibraryRecapRow() }
            if !needsSignIn {
                VideoFeed(
                    videos: vm.displayedVideos, menuContext: .card(removesFromHistory: section == .history),
                    onNearEnd: { vm.loadMore() })
                if vm.isLoading, !vm.displayedVideos.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding()
                }
                // The queue row keeps the overlay's status away: loading and errors show under it.
                if showsQueueRow, vm.displayedVideos.isEmpty, vm.isAwaitingContent || vm.error != nil {
                    FeedStatus(isLoading: vm.isAwaitingContent, isEmpty: true, error: vm.error) { vm.reload() }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                }
                // So does the Recap row: History's own states, loading and errors show under it.
                if section == .history, vm.displayedVideos.isEmpty {
                    Group {
                        if let historyStatus {
                            historyStatusView(historyStatus)
                        } else {
                            FeedStatus(isLoading: vm.isAwaitingContent, isEmpty: true, error: vm.error) { vm.reload() }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                }
            }
        }
    }

    private var currentQueueRow: some View {
        Button {
            navigate(.playlist(id: CurrentQueueStore.playlistID, title: String(localized: "Current Queue")))
        } label: {
            Label {
                LabeledContent("Current Queue") { Text("\(queueCount)") }
            } icon: {
                Image(systemName: AppSymbol.queue).foregroundStyle(.tint)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .cardHoverEffect()
        .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
    }

    /// The Current Queue row, on Playlists while the queue has videos. `queueCount` keeps its
    /// value in the other sections: they don't count it.
    private var showsQueueRow: Bool { section == .playlists && queueCount > 0 }

    /// Playlists are the account's; Subscriptions, History and Channels also work signed out.
    private var needsSignIn: Bool { !auth.isSignedIn && ![.subscriptions, .channels, .history].contains(section) }

    @ViewBuilder private var status: some View {
        if needsSignIn {
            ContentUnavailableView {
                Label(
                    "Sign in to see your \(section.title(signedIn: false).lowercased())",
                    systemImage: AppSymbol.personCircleQuestion)
            } actions: {
                Button("Sign In") { showsSignIn = true }.buttonStyle(.borderedProminent)
            }
        } else if !auth.isSignedIn, section == .subscriptions, !vm.isAwaitingContent, vm.displayedVideos.isEmpty {
            ContentUnavailableView {
                Label("Your favorite channels' latest videos show here", systemImage: AppSymbol.favorite)
            } description: {
                Text("Open a channel and tap Add to Favorites, or sign in.")
            } actions: {
                Button("Sign In") { showsSignIn = true }.buttonStyle(.borderedProminent)
            }
        } else if section == .history {
            // The Recap row heads the page when there is one: History's states show under it, in
            // `content`.
            EmptyView()
        } else {
            let isEmpty = section == .channels ? vm.channels.isEmpty : vm.displayedVideos.isEmpty && !showsQueueRow
            FeedStatus(isLoading: vm.isAwaitingContent, isEmpty: isEmpty, error: vm.error) { vm.reload() }
        }
    }
}

/// History's first row while a Recap has enough data: "Your month so far", its time, and the
/// Recap it opens. Its own view, so the statistics growing while a video plays update this row
/// only, not the whole Library.
private struct PhoneLibraryRecapRow: View {
    @Environment(LocalProfile.self) private var profile
    @Environment(\.navigate) private var navigate

    var body: some View {
        if let entry = RecapEntry.current(profile: profile) {
            Button {
                navigate(.recap(entry.period))
            } label: {
                Label {
                    LabeledContent {
                        Text(recapDuration(entry.totalSeconds))
                    } label: {
                        Text("Recap")
                        Text(entry.title)
                    }
                } icon: {
                    Image(systemName: AppSymbol.recap).foregroundStyle(RecapStyle.watching)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .cardHoverEffect()
            .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
        }
    }
}

extension PhoneLibraryView {
    fileprivate enum HistoryStatus { case off, nothingWatched }

    /// History's own states, signed in or out: off in Settings, or nothing watched yet. Nil
    /// otherwise: loading, an error, or videos the filter hides all fall to `FeedStatus`.
    fileprivate var historyStatus: HistoryStatus? {
        if store.settings.historyState == .disabled { return .off }
        guard !vm.isAwaitingContent, vm.error == nil, vm.videos.isEmpty else { return nil }
        return .nothingWatched
    }

    @ViewBuilder fileprivate func historyStatusView(_ status: HistoryStatus) -> some View {
        switch status {
        case .off:
            ContentUnavailableView(
                "Watch History Is Off", systemImage: AppSymbol.recentSearch,
                description: Text("Turn it on in Settings › Home & Feeds."))
        case .nothingWatched:
            ContentUnavailableView(
                "Nothing Watched Yet", systemImage: AppSymbol.recentSearch,
                description: Text(
                    DeviceWording.text(
                        iPhone: "Videos you watch on this iPhone appear here.",
                        iPad: "Videos you watch on this iPad appear here.")))
        }
    }
}

/// A channel in a list: its avatar, name and subscribers.
struct ChannelRow: View {
    let channel: Channel

    var body: some View {
        HStack(spacing: 12) {
            ChannelAvatar(url: channel.thumbnailURL, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.title.isEmpty ? String(localized: "Unknown channel") : channel.title)
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                if let count = channel.subscriberCount {
                    Text(count).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: AppSymbol.chevronRight).font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

/// A round avatar, a gray circle until it loads.
struct ChannelAvatar: View {
    let url: URL?
    var size: CGFloat = 40

    var body: some View {
        ThumbnailView(urls: [url].compactMap { $0 }, maxPixelSize: Int(size * 3))
            .frame(width: size, height: size)
            .clipShape(.circle)
    }
}
