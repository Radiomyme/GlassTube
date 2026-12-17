import SmartTubeCore
import SwiftUI

// MARK: - DontRecommendChannelButton
//
// "Don't Recommend Channel" in a card's context menu. The channel goes on the local block list
// (`AppSettings.blockedChannels`), which Home, the Library feeds and Search leave out on every
// load, signed in or out; Settings › Home & Feeds › Blocked Channels takes it off again. Signed
// in, YouTube is told as well.

struct DontRecommendChannelButton: View {
    let video: Video

    @Environment(AuthService.self) private var authService
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(TVCardPresenter.self) private var presenter: TVCardPresenter?

    var body: some View {
        if let channelId = VideoChannelStore.shared.channelId(of: video) {
            Button(role: .destructive) {
                store.settings.blockedChannels[channelId] = video.channelTitle
                NotificationCenter.default.post(
                    name: .hideChannelFromFeed, object: nil, userInfo: ["channelId": channelId])
                // The feeds go by the video's own channel ID, which a looked-up channel isn't.
                NotificationCenter.default.post(
                    name: .hideVideoFromFeed, object: nil, userInfo: ["videoId": video.id])
                let presenter = presenter
                let channel = video.channelTitle
                guard authService.isSignedIn else {
                    presenter?.notify(String(localized: "Channel Hidden"), detail: channel)
                    return
                }
                // The channel is hidden here whatever YouTube answers; a notice says when YouTube
                // itself couldn't be told, so it may still recommend the channel elsewhere.
                let video = video
                Task {
                    do {
                        try await api.sendFeedback(for: video, iconType: "BLOCK_CHANNEL")
                        presenter?.notify(String(localized: "Channel Hidden"), detail: channel)
                    } catch {
                        presenter?.notify(
                            String(localized: "Channel Hidden Here Only"),
                            detail: String(localized: "YouTube couldn't be told: \(error.localizedDescription)"),
                            isError: true)
                    }
                }
            } label: {
                Label("Don't Recommend Channel", systemImage: AppSymbol.blockChannel)
            }
        }
    }
}
