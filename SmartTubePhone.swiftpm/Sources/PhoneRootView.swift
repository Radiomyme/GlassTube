import SmartTubeKit
import SwiftUI

/// The tabs, and the player over them: any screen plays a video through `playVideo`.
struct PhoneRootView: View {
    @State private var playing: Video?

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house.fill") {
                PhoneHomeView()
            }
            Tab("Search", systemImage: "magnifyingglass", role: .search) {
                PhoneSearchView()
            }
        }
        .environment(\.playVideo, PlayVideoAction { playing = $0 })
        .fullScreenCover(item: $playing) { video in
            PhonePlayerView(video: video)
        }
    }
}

/// Opens the player on a video, from any screen.
struct PlayVideoAction {
    let play: @MainActor (Video) -> Void

    @MainActor func callAsFunction(_ video: Video) { play(video) }
}

extension EnvironmentValues {
    @Entry var playVideo = PlayVideoAction { _ in }
}
