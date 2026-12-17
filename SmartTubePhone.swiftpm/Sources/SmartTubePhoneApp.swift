import AVFoundation
import SmartTubeKit
import SwiftUI

@main
struct SmartTubePhoneApp: App {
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
            PhoneRootView()
                .appServices(services)
                .preferredColorScheme(.dark)
                .tint(PhoneTheme.accent)
        }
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
