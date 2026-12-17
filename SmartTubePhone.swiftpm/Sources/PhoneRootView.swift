import SmartTubeKit
import SwiftUI

/// The tabs, as on Apple TV (Home, Library, Settings, and Search), each with its own pages,
/// and the players over them: any screen plays through `PlayerPresenter`.
struct PhoneRootView: View {
    enum Section: Hashable {
        case home, library, settings, search
    }

    @State private var selection: Section = .home
    @State private var paths: [Section: [PhoneRoute]] = [:]
    @State private var player = PlayerPresenter()
    @State private var notices = NoticeCenter()

    var body: some View {
        @Bindable var player = player
        TabView(selection: $selection) {
            Tab("Home", systemImage: AppSymbol.home, value: .home) {
                stack(.home) { PhoneHomeView() }
            }
            Tab("Library", systemImage: AppSymbol.library, value: .library) {
                stack(.library) { PhoneLibraryView() }
            }
            Tab("Settings", systemImage: AppSymbol.settings, value: .settings) {
                stack(.settings) { PhoneSettingsView() }
            }
            Tab("Search", systemImage: AppSymbol.search, value: .search, role: .search) {
                stack(.search) { PhoneSearchView() }
            }
        }
        .notices(notices)
        .environment(player)
        .fullScreenCover(item: $player.video) { video in
            PhonePlayerView(video: video).environment(player)
        }
        .fullScreenCover(item: $player.shorts) { shorts in
            PhoneShortsPlayerView(videos: shorts.videos, startIndex: shorts.startIndex, fetchesMore: shorts.fetchesMore)
                .environment(player)
        }
        .onAppear {
            // The page under the player may already be that page (a video from its channel).
            player.leaveForRoute = { route in
                if paths[selection]?.last != route { paths[selection, default: []].append(route) }
            }
        }
    }

    private func stack(_ section: Section, @ViewBuilder root: () -> some View) -> some View {
        let path = Binding(get: { paths[section] ?? [] }, set: { paths[section] = $0 })
        return NavigationStack(path: path) {
            root().phoneRoutes(path)
        }
    }
}
