import Foundation
import Testing

@testable import GlassTubeCore

/// Shorts are hidden by default; settings saved before that hide them once, then keep the
/// user's choice.
@Suite("Hide Shorts default")
struct HideShortsDefaultTests {
    @Test("A new install hides Shorts")
    func newInstallHidesShorts() {
        #expect(AppSettings().hideShorts)
    }

    @Test("Settings saved before the default hide Shorts once")
    func oldSettingsHideShorts() throws {
        let json = Data(#"{"hideShorts": false}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: json).hideShorts)
    }

    @Test("Shorts turned back on stay on after a save")
    func choiceSurvivesRoundTrip() throws {
        var settings = AppSettings()
        settings.hideShorts = false
        let saved = try JSONEncoder().encode(settings)
        #expect(try !JSONDecoder().decode(AppSettings.self, from: saved).hideShorts)
    }
}
