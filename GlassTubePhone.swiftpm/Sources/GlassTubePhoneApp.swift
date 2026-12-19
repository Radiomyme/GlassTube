import AVFoundation
import GlassTubeKit
import SwiftUI

@main
struct GlassTubePhoneApp: App {
    /// Built once: the shared client, stores and long-lived view models.
    @State private var services: AppServices
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // A video app: sound plays with the ring switch on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        _services = State(initialValue: AppServices())
    }

    var body: some Scene {
        WindowGroup {
            // The theme reads the settings: inside `appServices`, which provides them.
            PhoneRootView()
                .modifier(ThemeFromSettings())
                .appServices(services)
        }
        // The tabs, search and refresh from a hardware keyboard, and in the iPad's menu bar.
        .commands { GlassTubeCommands() }
        // The token can have expired while the app was in the background.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await services.auth.refreshIfNeeded()
                services.auth.handleForeground()
            }
        }
    }
}

/// Settings › Interface: the theme and the accent color.
private struct ThemeFromSettings: ViewModifier {
    @Environment(SettingsStore.self) private var store

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(store.settings.themeName.colorScheme)
            .tint(store.settings.accentColor.color ?? PhoneTheme.accent)
    }
}
