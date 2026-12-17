import SmartTubeKit
import SwiftUI

/// A channel: its banner and header (subscribe or follow, and whether to skip its sponsors),
/// then its Videos or Shorts.
struct PhoneChannelView: View {
    let channelId: String

    private enum Tab: String, CaseIterable {
        case videos, shorts
    }

    @Environment(\.innerTubeAPI) private var api
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth
    @State private var model = LazyModel<ChannelViewModel>()
    @State private var tab: Tab = .videos
    @State private var isFollowedLocally = false

    private var vm: ChannelViewModel { model { ChannelViewModel(api: api) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let channel = vm.channel {
                    header(channel)
                    Picker("Tab", selection: $tab) {
                        Text("Videos").tag(Tab.videos)
                        Text("Shorts").tag(Tab.shorts)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    if tab == .shorts {
                        ShortsGrid(videos: vm.shorts)
                    } else {
                        VideoFeed(videos: vm.displayedVideos, onNearEnd: { vm.loadMore() })
                    }
                    if vm.isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
                }
            }
            .padding(.bottom)
        }
        .overlay {
            if vm.channel == nil {
                FeedStatus(isLoading: vm.error == nil, isEmpty: true, error: vm.error) {
                    vm.error = nil
                    vm.load(channelId: channelId)
                }
            }
        }
        .navigationTitle(vm.channel?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if vm.channel == nil, !vm.isLoading { vm.load(channelId: channelId) } }
        .onChange(of: FeedFilter(store.settings, for: .channelVideos), initial: true) { _, filter in
            vm.filter = filter
        }
        .task(id: vm.channel?.id) {
            guard let id = vm.channel?.id else { return }
            isFollowedLocally = await LocalSubscriptionStore.shared.isFollowing(id)
            if auth.isSignedIn { await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
        }
    }

    private func header(_ channel: Channel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let banner = channel.bannerURL {
                ThumbnailView(urls: [banner], maxPixelSize: 1200)
                    .aspectRatio(6, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: PhoneTheme.cornerRadius))
            }
            HStack(spacing: 14) {
                ChannelAvatar(url: channel.thumbnailURL, size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.title).font(.title3.bold())
                    if let subscribers = channel.subscriberCount {
                        Text(subscribers).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let description = channel.description, !description.isEmpty {
                Text(description).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing: 10) {
                subscribeButton(channel)
                sponsorBlockButton(channel)
            }
        }
        .padding(.horizontal)
    }

    /// Signed in, the account's subscription; signed out, a follow kept on the device.
    @ViewBuilder private func subscribeButton(_ channel: Channel) -> some View {
        if auth.isSignedIn {
            if let subscribed = SubscriptionStateStore.shared.isSubscribed(to: channel.id) {
                Button {
                    Task {
                        await SubscriptionStateStore.shared.toggle(channelId: channel.id, channel: channel, api: api)
                    }
                } label: {
                    Label(
                        subscribed ? "Subscribed" : "Subscribe",
                        systemImage: subscribed ? AppSymbol.subscribed : AppSymbol.subscribe)
                }
                .buttonStyle(.borderedProminent)
                .tint(subscribed ? Color(.systemGray4) : PhoneTheme.accent)
            }
        } else {
            Button {
                Task { await toggleFollow(channel) }
            } label: {
                Label(
                    isFollowedLocally ? "Following" : "Follow",
                    systemImage: isFollowedLocally ? AppSymbol.unfollow : AppSymbol.follow)
            }
            .buttonStyle(.borderedProminent)
            .tint(isFollowedLocally ? Color(.systemGray4) : PhoneTheme.accent)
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
        .buttonStyle(.bordered)
    }

    private func toggleFollow(_ channel: Channel) async {
        if isFollowedLocally {
            await LocalSubscriptionStore.shared.unfollow(channelId: channel.id)
        } else {
            await LocalSubscriptionStore.shared.follow(
                LocalChannel(id: channel.id, title: channel.title, thumbnailURL: channel.thumbnailURL))
        }
        isFollowedLocally.toggle()
    }
}
