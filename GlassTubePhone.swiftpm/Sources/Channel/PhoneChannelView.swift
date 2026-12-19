import GlassTubeKit
import SwiftUI

/// A channel: its banner and header (subscribe, or add to favorites signed out, and whether to
/// skip its sponsors),
/// then its Videos or Shorts.
struct PhoneChannelView: View {
    let channelId: String

    private enum Tab: String, CaseIterable {
        case videos, shorts
    }

    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @Environment(NoticeCenter.self) private var notices
    @State private var model = LazyModel<ChannelViewModel>()
    @State private var tab: Tab = .videos
    @State private var width: CGFloat = 0

    private var isWide: Bool { width >= AdaptiveLayout.wideWidth }

    private var vm: ChannelViewModel { model { ChannelViewModel(api: api) } }
    private var showsShorts: Bool { !vm.shorts.isEmpty && !store.settings.hideShorts }
    /// Settings › Interface › Accent Color, as the root's tint: a tint set here replaces it.
    private var accent: Color { store.settings.accentColor.color ?? PhoneTheme.accent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let channel = vm.channel {
                    header(channel)
                    // Shorts come only from the Home shelf and the Videos tab: without any, no
                    // picker, rather than a Shorts tab that stays blank. Hide Shorts hides it too.
                    if showsShorts {
                        Picker("Tab", selection: $tab) {
                            Text("Videos").tag(Tab.videos)
                            Text("Shorts").tag(Tab.shorts)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 360)
                        .padding(.horizontal)
                    }
                    if tab == .shorts, showsShorts {
                        ShortsGrid(videos: vm.shorts)
                    } else {
                        VideoFeed(videos: vm.displayedVideos, onNearEnd: { vm.loadMore() })
                    }
                    if vm.isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
                }
            }
            .padding(.bottom)
        }
        .onWidthChange { width = $0 }
        .overlay {
            if vm.channel == nil {
                FeedStatus(isLoading: vm.error == nil, isEmpty: true, error: vm.error) {
                    vm.error = nil
                    vm.load(channelId: channelId)
                }
            }
        }
        .refreshCommand { vm.load(channelId: channelId) }
        .onChange(of: showsShorts) { _, shows in if !shows { tab = .videos } }
        .navigationTitle(vm.channel?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if vm.channel == nil, !vm.isLoading { vm.load(channelId: channelId) } }
        .onChange(of: FeedFilter(store.settings, for: .channelVideos), initial: true) { _, filter in
            vm.filter = filter
        }
        .task(id: vm.channel?.id) {
            guard vm.channel != nil, auth.isSignedIn else { return }
            await SubscriptionStateStore.shared.loadListIfNeeded(api: api)
        }
    }

    private func header(_ channel: Channel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let banner = channel.bannerURL {
                ThumbnailView(urls: [banner], maxPixelSize: 1200)
                    .aspectRatio(6, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: PhoneTheme.cornerRadius))
            }
            // In a wide window the buttons sit beside the name; under the description otherwise.
            if isWide {
                HStack(spacing: 14) {
                    identity(channel)
                    Spacer(minLength: 24)
                    buttons(channel)
                }
            } else {
                identity(channel)
            }
            if let description = channel.description, !description.isEmpty {
                Text(description).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    .frame(maxWidth: AdaptiveLayout.readableWidth, alignment: .leading)
            }
            if !isWide { buttons(channel) }
        }
        .padding(.horizontal)
    }

    private func identity(_ channel: Channel) -> some View {
        HStack(spacing: 14) {
            ChannelAvatar(url: channel.thumbnailURL, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(channel.title).font(.title3.bold())
                if let subscribers = channel.subscriberCount {
                    Text(subscribers).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func buttons(_ channel: Channel) -> some View {
        HStack(spacing: 10) {
            subscribeButton(channel)
            sponsorBlockButton(channel)
        }
    }

    /// Signed in, the account's subscription; signed out, a favorite kept on the device.
    @ViewBuilder private func subscribeButton(_ channel: Channel) -> some View {
        if auth.isSignedIn {
            if let subscribed = SubscriptionStateStore.shared.isSubscribed(to: channel.id) {
                Button {
                    setSubscribed(!subscribed, channel: channel)
                } label: {
                    Label(
                        subscribed ? "Subscribed" : "Subscribe",
                        systemImage: subscribed ? AppSymbol.subscribed : AppSymbol.subscribe)
                }
                .buttonStyle(.borderedProminent)
                .tint(subscribed ? Color(.systemGray4) : accent)
                // A tap while the request is on its way would be ignored.
                .disabled(SubscriptionStateStore.shared.pending.contains(channel.id))
            }
        } else {
            FavoriteChannelButton(
                channel: LocalChannel(id: channel.id, title: channel.title, thumbnailURL: channel.thumbnailURL))
        }
    }

    /// Settings › SponsorBlock › Excluded Channels, from the channel.
    private func sponsorBlockButton(_ channel: Channel) -> some View {
        let isExcluded = store.settings.sponsorBlockExcludedChannels[channel.id] != nil
        return Button {
            if isExcluded {
                store.settings.sponsorBlockExcludedChannels.removeValue(forKey: channel.id)
            } else {
                store.settings.sponsorBlockExcludedChannels[channel.id] = channel.title
            }
        } label: {
            Label(isExcluded ? "Skip Sponsors: Off" : "Skip Sponsors: On", systemImage: AppSymbol.skipSegment)
        }
        .buttonStyle(.glass)
        .tint(.primary)
    }

    /// The store shows the new state at once and puts it back when the request fails: say so,
    /// as a card's menu does.
    private func setSubscribed(_ subscribe: Bool, channel: Channel) {
        Task {
            let succeeded = await SubscriptionStateStore.shared.setSubscribed(
                subscribe, channelId: channel.id, channel: channel, api: api)
            guard !succeeded else { return }
            let title =
                subscribe ? String(localized: "Could Not Subscribe") : String(localized: "Could Not Unsubscribe")
            notices.notify(title, detail: channel.title, isError: true)
        }
    }
}
