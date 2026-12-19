import GlassTubeKit
import SwiftUI

/// What scrolls under the video: the title and channel, the actions and the description, then,
/// with no Up Next column beside the video, autoplay's countdown and the related videos.
struct PlayerDetailsColumn: View {
    let video: Video
    let vm: PlaybackViewModel
    /// Up Next has its own column beside the video (wide windows).
    let upNextBeside: Bool
    let horizontalPadding: CGFloat
    let showComments: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !upNextBeside, let upNext = vm.upNext { UpNextCard(countdown: upNext, vm: vm) }
                VideoDetails(video: video, vm: vm)
                PlayerActions(vm: vm, video: video, showComments: showComments)
                VideoDescription(vm: vm, video: video)
                if !upNextBeside, !vm.relatedVideos.isEmpty {
                    Text("Up Next").font(.headline)
                    RelatedVideos(vm: vm)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical)
        }
    }
}

/// Up Next beside the video, as in YouTube for iPad: autoplay's countdown, then the related
/// videos.
struct UpNextColumn: View {
    let vm: PlaybackViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let upNext = vm.upNext { UpNextCard(countdown: upNext, vm: vm) }
                if !vm.relatedVideos.isEmpty {
                    Text("Up Next").font(.headline)
                    RelatedVideos(vm: vm)
                }
            }
            .padding(.trailing, PlayerLayout.videoInset)
            .padding(.vertical, PlayerLayout.videoInset)
        }
        .scrollIndicators(.hidden)
    }
}

/// The related videos, as rows: one column on iPhone and in Up Next's column, as many as fit
/// under a wider video (iPad in portrait).
private struct RelatedVideos: View {
    let vm: PlaybackViewModel

    private static let columns = [GridItem(.adaptive(minimum: 340), spacing: 16, alignment: .top)]

    var body: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 14) {
            ForEach(vm.relatedVideos, id: \.gridID) { related in
                Button {
                    vm.load(video: related)
                } label: {
                    VideoListRow(video: related)
                }
                .buttonStyle(.plain)
                .contentShape(.hoverEffect, .rect(cornerRadius: PhoneTheme.cornerRadius).inset(by: -6))
                .hoverEffect(.highlight)
                .videoMenu(related)
            }
        }
    }
}

/// The title, channel (with Subscribe, or the favorites star signed out), views and age of the
/// playing video, and why it doesn't play.
struct VideoDetails: View {
    let video: Video
    let vm: PlaybackViewModel
    @Environment(\.navigate) private var navigate
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(SettingsStore.self) private var store
    @Environment(AuthService.self) private var auth

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(vm.displayTitle.isEmpty ? video.shownTitle : vm.displayTitle)
                .font(horizontalSizeClass == .regular ? .title2.bold() : .title3.bold())
            if !video.metadataLine.isEmpty {
                Text(video.metadataLine).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    if let channelId = vm.currentChannelId { navigate(.channel(id: channelId)) }
                } label: {
                    Text(video.channelTitle).font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(vm.currentChannelId == nil)
                Spacer()
                if !auth.isSignedIn, let channelId = vm.currentChannelId {
                    FavoriteChannelButton(
                        channel: LocalChannel(id: channelId, title: video.channelTitle), isCompact: true)
                } else if let subscribed = vm.subscribedToCurrentChannel {
                    // Subscribe takes the accent color picked in Settings, as the root's tint.
                    Button(subscribed ? "Subscribed" : "Subscribe") { vm.toggleSubscription() }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .tint(subscribed ? Color(.systemGray4) : store.settings.accentColor.color ?? PhoneTheme.accent)
                }
            }
            if let error = vm.error {
                Label(error.localizedDescription, systemImage: AppSymbol.warning)
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.accent)
            }
        }
    }
}
