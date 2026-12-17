import SmartTubeKit
import SwiftUI

/// The player: the video on top, its title and channel under it, then Up Next. The same
/// `PlaybackViewModel` as on Apple TV picks the stream, skips sponsors and records history.
struct PhonePlayerView: View {
    let video: Video
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.innerTubeAPI) private var api
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @State private var holder = PlaybackViewModelHolder()

    var body: some View {
        let vm = holder.viewModel(api: api)
        let current = vm.currentVideo ?? video
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "chevron.down") { dismiss() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .padding()
                Spacer()
            }
            SystemVideoPlayer(player: vm.player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(.black)
                .overlay { if vm.isLoading { ProgressView().tint(.white) } }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VideoDetails(video: current, title: vm.displayTitle, error: vm.error)
                    if !vm.relatedVideos.isEmpty {
                        Text("Up Next").font(.headline).padding(.top, 6)
                        ForEach(vm.relatedVideos) { related in
                            Button { vm.load(video: related) } label: { VideoListRow(video: related) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding()
            }
        }
        .background(.background)
        .onAppear {
            // Before loading: history, SponsorBlock and the requests need them.
            vm.updateSettings(store.settings)
            vm.updateAuthToken(auth.accessToken)
            vm.load(video: vm.currentVideo ?? video)
            vm.setPlaybackSpeed(vm.effectivePlaybackSpeed)
        }
        .onChange(of: store.settings) { _, settings in vm.updateSettings(settings) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { vm.handleBackground() }
            if phase == .active { vm.handleForeground() }
        }
        .onDisappear { vm.close() }
    }
}

/// The title, channel, views and age of the playing video, and why it doesn't play.
private struct VideoDetails: View {
    let video: Video
    let title: String
    let error: Error?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.isEmpty ? video.shownTitle : title).font(.title3.bold())
            Text(video.channelTitle).font(.subheadline.weight(.medium))
            if !video.metadataLine.isEmpty {
                Text(video.metadataLine).font(.caption).foregroundStyle(.secondary)
            }
            if let error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(PhoneTheme.accent)
            }
        }
    }
}

/// Builds the player's view model on first use and keeps it: the view's init runs again on
/// every re-evaluation, and a view model built there each time would take over the player.
@MainActor
final class PlaybackViewModelHolder {
    private var viewModel: PlaybackViewModel?

    func viewModel(api: InnerTubeAPI) -> PlaybackViewModel {
        if let viewModel { return viewModel }
        let created = PlaybackViewModel(api: api)
        viewModel = created
        return created
    }
}
