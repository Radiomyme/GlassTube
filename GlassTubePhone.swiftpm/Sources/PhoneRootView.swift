import GlassTubeKit
import SwiftUI

/// The tabs, as on Apple TV (Home, Library, Settings, and Search), each with its own pages,
/// and the players over them: any screen plays through `PlayerPresenter`. A tab bar on iPhone;
/// in a wide window the tabs can also show as a sidebar. One per window: each iPad window has
/// its own tabs, pages, search and player over the app's shared services.
struct PhoneRootView: View {
    enum Section: Hashable {
        case home, library, settings, search
    }

    @Environment(\.innerTubeAPI) private var api
    @State private var commands = SceneCommands()
    @State private var paths: [Section: [PhoneRoute]] = [:]
    @State private var player = PlayerPresenter()
    @State private var notices = NoticeCenter()
    /// This window's search: another window's query and results don't show here.
    @State private var search = LazyModel<SearchViewModel>()

    var body: some View {
        @Bindable var player = player
        @Bindable var commands = commands
        TabView(selection: $commands.tab) {
            Tab("Home", systemImage: AppSymbol.home, value: .home) {
                stack(.home) { PhoneHomeView() }
            }
            Tab("Library", systemImage: AppSymbol.library, value: .library) {
                stack(.library) { PhoneLibraryView() }
            }
            Tab("Settings", systemImage: AppSymbol.settings, value: .settings) {
                SettingsTab(path: path(.settings))
            }
            Tab("Search", systemImage: AppSymbol.search, value: .search, role: .search) {
                stack(.search) { PhoneSearchView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .notices(notices)
        .environment(player)
        .environment(commands)
        .environment(search { SearchViewModel(api: api) })
        .focusedSceneValue(commands)
        .fullScreenCover(item: $player.video) { video in
            PhonePlayerView(video: video).environment(player)
        }
        .fullScreenCover(item: $player.shorts) { shorts in
            PhoneShortsPlayerView(videos: shorts.videos, startIndex: shorts.startIndex, fetchesMore: shorts.fetchesMore)
                .environment(player)
        }
        .onChange(of: player.video != nil || player.shorts != nil) { _, shown in commands.isPlayerShown = shown }
        .onAppear {
            // The page under the player may already be that page (a video from its channel).
            player.leaveForRoute = { route in
                if paths[commands.tab]?.last != route { paths[commands.tab, default: []].append(route) }
            }
        }
    }

    private func path(_ section: Section) -> Binding<[PhoneRoute]> {
        Binding(get: { paths[section] ?? [] }, set: { paths[section] = $0 })
    }

    private func stack(_ section: Section, @ViewBuilder root: () -> some View) -> some View {
        let path = path(section)
        return NavigationStack(path: path) {
            root().phoneRoutes(path)
        }
    }
}
