import GlassTubeKit
import SwiftUI

/// Settings › Personalization: learning from what is watched on this iPhone, Apple Intelligence,
/// the taste learned so far, and erasing it. Everything here stays on the device.
struct PersonalizationSettings: View {
    @Environment(SettingsStore.self) private var store
    @Environment(LocalProfile.self) private var profile
    @Environment(TasteIntelligenceProvider.self) private var intelligence
    @State private var taste: TasteSummary?
    @State private var confirmsErase = false

    /// How many genres and channels "Your Taste" lists.
    static let tasteCount = 5

    var body: some View {
        @Bindable var store = store
        let historyOn = store.settings.historyState == .enabled
        Form {
            Section {
                Toggle("Learn From What I Watch", isOn: $store.settings.personalizationEnabled)
                    .disabled(!historyOn)
            } footer: {
                Text(
                    historyOn
                        ? "Everything stays on this device. Nothing is sent to YouTube or Apple."
                        : "Turn on Watch History to use this.")
            }
            if intelligence.status != .deviceNotEligible {
                Section {
                    Toggle("Use Apple Intelligence", isOn: $store.settings.appleIntelligenceEnabled)
                } footer: {
                    if intelligence.status == .available {
                        // Core's line names the iPhone: the device is only known here.
                        Text(
                            DeviceWording.text(
                                iPhone: "Texts are written on this iPhone.", iPad: "Texts are written on this iPad."))
                    } else if intelligence.status != .turnedOff {
                        Text(intelligence.status.displayText)
                    }
                }
            }
            tasteSection
            Section {
                Button("Erase Recap and Taste Data", role: .destructive) { confirmsErase = true }
                    .confirmationDialog(
                        "Erase Recap and Taste Data", isPresented: $confirmsErase, titleVisibility: .visible
                    ) {
                        Button("Erase", role: .destructive) {
                            profile.eraseAll()
                            Task { await loadTaste() }
                        }
                    } message: {
                        Text(
                            "This erases your Recap statistics, local likes and dislikes, Not Interested choices and learned genres on this device. Watch history is kept."
                        )
                    }
            }
        }
        .navigationTitle("Personalization")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadTaste() }
        // The status may have changed in Settings while the app was away.
        .onAppear { intelligence.refresh() }
    }

    /// The top genres and channels, read-only.
    @ViewBuilder private var tasteSection: some View {
        Section("Your Taste") {
            if let taste {
                if taste.genres.isEmpty, taste.channels.isEmpty {
                    Text("Nothing learned yet.").foregroundStyle(.secondary)
                }
                ForEach(taste.genres, id: \.genre) { item in
                    LabeledContent {
                        Text(item.share, format: .percent.precision(.fractionLength(0)))
                    } label: {
                        Label(item.genre.displayName, systemImage: AppSymbol.genre(item.genre))
                    }
                }
                ForEach(taste.channels, id: \.key) { channel in
                    Label(channel.title, systemImage: AppSymbol.channel)
                }
            } else {
                ProgressView()
            }
        }
    }

    private func loadTaste() async {
        let followed = await LocalSubscriptionStore.shared.allChannels()
        let followedTitles = Dictionary(followed.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        taste = TasteSummary(
            await profile.taste(), profile: profile, followedTitles: followedTitles, count: Self.tasteCount)
    }
}

/// What "Your Taste" lists: the top genres by share, and the channels liked most by name.
private struct TasteSummary {
    struct GenreItem {
        let genre: Genre
        let share: Double
    }

    struct ChannelItem {
        let key: String
        let title: String
    }

    let genres: [GenreItem]
    let channels: [ChannelItem]

    @MainActor init(_ taste: TasteProfile, profile: LocalProfile, followedTitles: [String: String], count: Int) {
        genres = taste.genreShare
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .prefix(count)
            .map { GenreItem(genre: $0.key, share: $0.value) }
        let titles = Self.channelTitles(profile).merging(followedTitles.filter { !$0.value.isEmpty }) { recap, _ in
            recap
        }
        channels = taste.channelAffinity
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .compactMap { key, _ in
                let title = titles[key] ?? (key.hasPrefix("t:") ? String(key.dropFirst(2)) : "")
                return title.isEmpty ? nil : ChannelItem(key: key, title: title)
            }
            .prefix(count)
            .map { $0 }
    }

    /// Channel names by key, from the Recap months (the latest month's name) and the votes; the
    /// followed channels' names fill in the others.
    @MainActor private static func channelTitles(_ profile: LocalProfile) -> [String: String] {
        var titles: [String: String] = [:]
        for feedback in profile.feedback.entries.values where !feedback.channelTitle.isEmpty {
            titles[feedback.channelKey] = feedback.channelTitle
        }
        for (_, month) in profile.stats.months.sorted(by: { $0.key < $1.key }) {
            for (key, tally) in month.channels where !tally.title.isEmpty {
                titles[key] = tally.title
            }
        }
        return titles
    }
}
