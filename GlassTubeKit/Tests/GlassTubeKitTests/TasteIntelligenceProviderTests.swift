import Foundation
import Testing

@testable import GlassTubeCore
@testable import GlassTubeKit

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

// MARK: - The model's ids
//
// The model may dress the id it copies back; its digits alone are read, and only ids asked for
// are kept.

@Suite("PromptID")
struct PromptIDTests {
    @Test("reads the id's digits", arguments: ["1", " 1", "1 ", "Row 1", "row 1", "#1", "Row 1:"])
    func readsDigits(_ id: String) {
        #expect(PromptID.index(id, count: 2) == 0)
    }

    @Test("drops ids not asked for", arguments: ["", "Row", "0", "3", "-", "UCmusic"])
    func dropsOthers(_ id: String) {
        #expect(PromptID.index(id, count: 2) == nil)
    }

    @Test("no item: nothing kept")
    func emptyBatch() {
        #expect(PromptID.index("1", count: 0) == nil)
    }
}
