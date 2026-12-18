import SmartTubeKit
import SwiftUI

/// A page pushed in a tab: a channel, a playlist, all of a Home row, or a Recap.
enum PhoneRoute: Hashable {
    case channel(id: String)
    case playlist(id: String, title: String)
    case homeRow(id: String)
    case recap(RecapPeriod)
}

/// Pushes a page in the current tab, from a card's menu or a page's buttons.
struct NavigateAction {
    let push: @MainActor (PhoneRoute) -> Void

    @MainActor func callAsFunction(_ route: PhoneRoute) { push(route) }
}

extension EnvironmentValues {
    @Entry var navigate = NavigateAction { _ in }
}

extension View {
    /// The pages of one tab's `NavigationStack`, and `navigate` for its screens. Pushed pages
    /// get `navigate` again: they take the stack's environment, not the root's.
    /// A page already on top (Open Channel on one of the channel's own videos) isn't pushed again.
    func phoneRoutes(_ path: Binding<[PhoneRoute]>) -> some View {
        let navigate = NavigateAction { route in
            if path.wrappedValue.last != route { path.wrappedValue.append(route) }
        }
        return
            self
            .navigationDestination(for: PhoneRoute.self) { route in
                PhoneRouteDestination(route: route).environment(\.navigate, navigate)
            }
            .environment(\.navigate, navigate)
    }
}

private struct PhoneRouteDestination: View {
    let route: PhoneRoute

    var body: some View {
        switch route {
        case .channel(let id): PhoneChannelView(channelId: id)
        case .playlist(let id, let title): PhonePlaylistView(playlistId: id, title: title)
        case .homeRow(let id): HomeRowPage(rowID: id)
        case .recap(let period): PhoneRecapView(period: period)
        }
    }
}
