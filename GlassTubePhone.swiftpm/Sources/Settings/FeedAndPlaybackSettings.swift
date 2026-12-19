import GlassTubeKit
import SwiftUI

// MARK: - Home & Feeds

struct HomeAndFeedsSettings: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Home Rows") {
                ForEach(HomeRowKind.allCases, id: \.self) { kind in
                    Toggle(LocalizedStringKey(kind.settingsTitle), isOn: homeRow(kind))
                }
                Picker("Recommended From", selection: $store.settings.tvRecommendedAge) {
                    ForEach(RecommendedAge.allCases, id: \.self) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
            }
            Section {
                Toggle("Hide Shorts", isOn: $store.settings.hideShorts)
                Toggle("Hide Live Shorts", isOn: $store.settings.hideLiveShorts)
                Toggle("Hide Video Premieres", isOn: $store.settings.hideVideoPremieres)
                NavigationLink("Blocked Channels (\(store.settings.blockedChannels.count))") {
                    ChannelListSettings(
                        title: "Blocked Channels", emptyTitle: "No Blocked Channels",
                        emptyDescription:
                            "Choose \u{201C}Don't Recommend Channel\u{201D} on a video to hide its channel from Home, Subscriptions and Search.",
                        emptySymbol: AppSymbol.blockChannel, footer: "Swipe a channel away to show its videos again.",
                        channels: $store.settings.blockedChannels)
                }
            }
            Section {
                Picker("Watch History", selection: $store.settings.historyState) {
                    Text("Enabled").tag(AppSettings.HistoryState.enabled)
                    Text("Disabled").tag(AppSettings.HistoryState.disabled)
                }
                if !LocalWatchHistoryStore.shared.entries.isEmpty {
                    Button("Clear Watch History on This Device", role: .destructive) {
                        LocalWatchHistoryStore.shared.clear()
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        "Watch history is saved on this device. GlassTube also tries to report watches to your YouTube account, but YouTube may not always record them."
                    )
                    Text("Your Recap and taste are kept; erase them in Personalization.")
                }
            }
        }
        .navigationTitle("Home & Feeds")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func homeRow(_ kind: HomeRowKind) -> Binding<Bool> {
        Binding(
            get: { store.settings.tvHomeRows.contains(kind) },
            set: { isOn in
                if isOn { store.settings.tvHomeRows.insert(kind) } else { store.settings.tvHomeRows.remove(kind) }
            })
    }
}

/// A list of channels kept by ID (blocked, or excluded from SponsorBlock); swiping one away
/// takes it off.
struct ChannelListSettings: View {
    let title: LocalizedStringKey
    let emptyTitle: LocalizedStringKey
    let emptyDescription: LocalizedStringKey
    let emptySymbol: String
    let footer: LocalizedStringKey
    @Binding var channels: [String: String]

    var body: some View {
        let sorted = channels.sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
        List {
            Section {
                ForEach(sorted, id: \.key) { channelId, channelTitle in
                    Text(verbatim: channelTitle.isEmpty ? channelId : channelTitle)  // verbatim: a name
                        .swipeActions {
                            Button("Remove", role: .destructive) { channels.removeValue(forKey: channelId) }
                        }
                }
            } footer: {
                if !sorted.isEmpty { Text(footer) }
            }
        }
        .overlay {
            if sorted.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: emptySymbol, description: Text(emptyDescription))
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Player

struct PlayerSettings: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Playback Speed", selection: $store.settings.playbackSpeed) {
                    ForEach(AppSettings.availableSpeeds, id: \.self) { speed in
                        Text(speed == 1.0 ? "Normal" : "\(speed, specifier: "%.2g")×").tag(speed)
                    }
                }
                Toggle("Remember Speed per Channel", isOn: $store.settings.rememberSpeedPerChannel)
                Picker("Default Quality", selection: $store.settings.preferredQuality) {
                    ForEach(AppSettings.VideoQuality.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Picker("Preferred Audio Language", selection: $store.settings.preferredAudioLanguage) {
                    ForEach(Self.audioLanguageCodes, id: \.self) { Self.audioLanguageName($0).tag($0) }
                }
            }
            Section {
                Toggle("Autoplay next video", isOn: $store.settings.autoplayEnabled)
                Toggle("Shuffle", isOn: $store.settings.shuffleEnabled)
                Toggle("Loop Video", isOn: $store.settings.loopEnabled)
                Toggle("Keep Up with Live", isOn: $store.settings.keepUpWithLive)
            }
            Section {
                Toggle("Play in Background", isOn: $store.settings.playsInBackground)
            } footer: {
                Text(
                    DeviceWording.text(
                        iPhone: "A video goes on playing, sound only, when you leave the app or lock the iPhone.",
                        iPad: "A video goes on playing, sound only, when you leave the app or lock the iPad."))
            }
        }
        .navigationTitle("Player")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let audioLanguageCodes: [String?] = [
        nil, "en", "es", "fr", "de", "ja", "ko", "pt-BR", "zh-Hans", "original",
    ]

    private static func audioLanguageName(_ code: String?) -> Text {
        switch code {
        case nil: return Text("System Default")
        case "original"?: return Text("Original Track Only")
        case let code?:
            let name = Locale.current.localizedString(forIdentifier: code) ?? code
            return Text(verbatim: name)  // verbatim: Locale's name for the language
        }
    }
}

// MARK: - SponsorBlock & DeArrow

struct SponsorBlockSettings: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Enable SponsorBlock", isOn: $store.settings.sponsorBlockEnabled)
                if store.settings.sponsorBlockEnabled {
                    ForEach(SponsorSegment.Category.allCases, id: \.self) { category in
                        Picker(selection: action(for: category)) {
                            Text("Skip").tag(AppSettings.SponsorBlockAction.skip)
                            Text("Show Skip Button").tag(AppSettings.SponsorBlockAction.showToast)
                            Text("Nothing").tag(AppSettings.SponsorBlockAction.nothing)
                        } label: {
                            Label {
                                Text(category.displayName)
                            } icon: {
                                Circle().fill(category.color).frame(width: 14, height: 14)
                            }
                        }
                    }
                    Picker("Min. Segment Length", selection: $store.settings.sponsorBlockMinSegmentDuration) {
                        ForEach([0.0, 1.0, 2.0, 5.0, 10.0], id: \.self) { seconds in
                            if seconds == 0 { Text("Off").tag(seconds) } else { Text("\(Int(seconds))s").tag(seconds) }
                        }
                    }
                    NavigationLink("Excluded Channels (\(store.settings.sponsorBlockExcludedChannels.count))") {
                        ChannelListSettings(
                            title: "Excluded Channels", emptyTitle: "No Excluded Channels",
                            emptyDescription:
                                "Open a channel and select \u{201C}Skip Sponsors: On\u{201D} to add it here.",
                            emptySymbol: AppSymbol.unsubscribe,
                            footer: "Swipe a channel away to skip sponsors on it again.",
                            channels: $store.settings.sponsorBlockExcludedChannels)
                    }
                }
            } header: {
                Text("SponsorBlock")
            } footer: {
                Text(
                    "Skip \u{2014} skips automatically. Show Skip Button \u{2014} tap it to skip. Nothing \u{2014} plays through."
                )
            }
            Section {
                Toggle("Enable DeArrow", isOn: $store.settings.deArrowEnabled)
                Toggle("DeArrow Thumbnails", isOn: $store.settings.deArrowThumbnailsEnabled)
                    .disabled(!store.settings.deArrowEnabled)
            } header: {
                Text("DeArrow")
            } footer: {
                Text(
                    "Replace clickbait titles with community-sourced ones. Titles are looked up by part of a hash, so DeArrow doesn't learn which videos you see. Its thumbnails need the video ID itself."
                )
            }
        }
        .navigationTitle("SponsorBlock & DeArrow")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func action(for category: SponsorSegment.Category) -> Binding<AppSettings.SponsorBlockAction> {
        Binding(
            get: { store.settings.sponsorBlockActions[category] ?? .nothing },
            set: { store.settings.sponsorBlockActions[category] = $0 })
    }
}
