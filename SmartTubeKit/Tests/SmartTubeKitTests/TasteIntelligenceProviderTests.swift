import Foundation
import Testing

@testable import SmartTubeCore
@testable import SmartTubeKit

// MARK: - TasteIntelligenceProvider
//
// Kit's tests run on the tvOS Simulator: Apple TV has no on-device model, so the provider always
// gives the templates there, whatever the setting says.

@MainActor
@Suite("TasteIntelligenceProvider")
struct TasteIntelligenceProviderTests {
    #if os(tvOS)
    @Test("on Apple TV: the templates, unavailable on this device")
    func templatesOnAppleTV() async {
        let provider = TasteIntelligenceProvider(enabled: true)
        #expect(provider.status == .unavailableOnThisDevice)
        #expect(provider.active is TemplateTasteIntelligence)

        provider.update(enabled: false)
        #expect(provider.status == .unavailableOnThisDevice)
        #expect(provider.active is TemplateTasteIntelligence)

        provider.update(enabled: true)
        provider.refresh()
        #expect(provider.status == .unavailableOnThisDevice)
        #expect(provider.active is TemplateTasteIntelligence)
        // The templates have no opinion on genres or rows.
        let sample = ChannelSample(key: "UC1", title: "Chan", recentTitles: [])
        #expect(await provider.active.classifyChannels([sample]).isEmpty)
        let query = BecauseQuery(rowID: "because.UC1", channelTitle: "Chan", candidateTitles: ["A"])
        #expect(await provider.active.becauseLines([query], locale: Locale(identifier: "en")).isEmpty)
    }
    #endif
}
