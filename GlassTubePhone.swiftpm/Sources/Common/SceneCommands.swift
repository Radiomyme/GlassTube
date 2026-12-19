import SwiftUI

/// What the keyboard shortcuts and the iPad's menu bar act on: the tabs, the search field and the
/// page on screen, in the window in front. Each window has its own.
@MainActor
@Observable
final class SceneCommands {
    /// The tab on screen; the root shows it.
    var tab: PhoneRootView.Section = .home
    /// Goes up each time ⌘F asks for the search field: Search gives it the keyboard.
    private(set) var searchFieldRequests = 0
    /// A player covers the tabs: the page under it isn't refreshed, nor the tab or search field
    /// behind it changed.
    var isPlayerShown = false
    /// What Refresh does on the page on screen, set by the page while it shows.
    private(set) var refresh: (@MainActor () -> Void)?
    @ObservationIgnored private var refreshOwner: UUID?

    var canRefresh: Bool { refresh != nil && !isPlayerShown }
    /// The tabs and the search field are on screen, not under a player.
    var canNavigate: Bool { !isPlayerShown }

    func focusSearchField() {
        tab = .search
        searchFieldRequests += 1
    }

    func setRefresh(_ action: @escaping @MainActor () -> Void, owner: UUID) {
        refresh = action
        refreshOwner = owner
    }

    /// The page that set Refresh left the screen; a page shown since keeps its own.
    func clearRefresh(owner: UUID) {
        guard refreshOwner == owner else { return }
        refresh = nil
        refreshOwner = nil
    }
}

extension View {
    /// ⌘R (Refresh in the menu bar) runs `action` while this page is on screen.
    func refreshCommand(_ action: @escaping @MainActor () -> Void) -> some View {
        modifier(RefreshCommand(action: action))
    }
}

private struct RefreshCommand: ViewModifier {
    let action: @MainActor () -> Void
    @Environment(SceneCommands.self) private var commands
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { commands.setRefresh(action, owner: owner) }
            .onDisappear { commands.clearRefresh(owner: owner) }
    }
}

/// The menu bar's Go menu on iPad, and its shortcuts with a hardware keyboard: ⌘1 to ⌘4 for the
/// tabs, ⌘F for the search field, ⌘R to refresh the page.
struct GlassTubeCommands: Commands {
    @FocusedValue(SceneCommands.self) private var commands

    var body: some Commands {
        CommandMenu("Go") {
            tabButton("Home", .home, key: "1")
            tabButton("Library", .library, key: "2")
            tabButton("Settings", .settings, key: "3")
            tabButton("Search", .search, key: "4")
            Divider()
            Button("Search YouTube") { commands?.focusSearchField() }
                .keyboardShortcut("f")
                .disabled(commands?.canNavigate != true)
            Button("Refresh") { commands?.refresh?() }
                .keyboardShortcut("r")
                .disabled(commands?.canRefresh != true)
        }
    }

    private func tabButton(
        _ title: LocalizedStringKey, _ tab: PhoneRootView.Section, key: KeyEquivalent
    ) -> some View {
        Button(title) { commands?.tab = tab }
            .keyboardShortcut(key)
            .disabled(commands?.canNavigate != true)
    }
}
