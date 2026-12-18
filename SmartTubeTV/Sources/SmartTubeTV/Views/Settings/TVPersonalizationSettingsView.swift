import SmartTubeCore
import SwiftUI

// MARK: - TVPersonalizationSettingsView
//
// Settings › Personalization: whether the app learns from what is watched on this device (For
// You, "Because you watch" and the genres), what it learned, and a way to erase the Recap and
// taste data. Apple TV has no Apple Intelligence: Recap's texts come from templates. The
// sections go in the category page's Form.

struct TVPersonalizationSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(LocalProfile.self) private var profile
    @State private var taste = TVTasteSummary.empty
    @State private var confirmErase = false
    /// Bumped by an erase, to read the taste again.
    @State private var eraseCount = 0

    var body: some View {
        @Bindable var store = store
        let historyIsOff = store.settings.historyState == .disabled
        Group {
            Section {
                Toggle("Learn From What I Watch", isOn: $store.settings.personalizationEnabled)
                    .disabled(historyIsOff)
                    .accessibilityIdentifier(AccessibilityID.personalizationToggle)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if historyIsOff {
                        Text("Turn on Watch History to use this.")
                    } else {
                        Text("Everything stays on this device. Nothing is sent to YouTube or Apple.")
                    }
                    Text("On Apple TV, Recap texts are written from templates.")
                }
            }
            if !taste.isEmpty {
                Section("Your Taste") {
                    if !taste.genres.isEmpty {
                        tasteRow("Top Genres", taste.genres.map(\.displayName))
                    }
                    if !taste.channels.isEmpty {
                        tasteRow("Top Channels", taste.channels)
                    }
                }
            }
            Section {
                Button {
                    confirmErase = true
                } label: {
                    TVDestructiveRowLabel(title: "Erase Recap and Taste Data")
                }
                .accessibilityIdentifier(AccessibilityID.personalizationErase)
                .confirmationDialog(
                    "Erase Recap and Taste Data", isPresented: $confirmErase, titleVisibility: .visible
                ) {
                    Button("Erase", role: .destructive) {
                        profile.eraseAll()
                        eraseCount += 1
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(
                        "This erases your Recap statistics, local likes and dislikes, Not Interested choices and learned genres on this device. Watch history is kept."
                    )
                }
            }
        }
        .task(id: eraseCount) {
            taste = TVTasteSummary.make(await profile.taste(), months: profile.stats.months)
        }
    }

    private func tasteRow(_ title: LocalizedStringKey, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            Text(names.formatted(.list(type: .and).locale(.appLanguage)))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - TVTasteSummary

/// "Your Taste": the taste profile's top genres and the names of its top channels.
struct TVTasteSummary: Equatable {
    static let limit = 5
    static let empty = TVTasteSummary(genres: [], channels: [])

    let genres: [Genre]
    let channels: [String]

    var isEmpty: Bool { genres.isEmpty && channels.isEmpty }

    /// The `limit` genres with the largest shares, and the `limit` channels with the highest
    /// positive affinity, named as the latest month that tallied them names them (a channel
    /// with no name there is left out). Ties go in a stable order.
    static func make(_ taste: TasteProfile, months: [String: RecapMonth]) -> TVTasteSummary {
        let genres = taste.genreShare
            .filter { $0.value > 0 && $0.key != .other }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .prefix(limit)
            .map(\.key)
        var names: [String: String] = [:]
        for monthKey in months.keys.sorted() {
            for (channelKey, tally) in months[monthKey]?.channels ?? [:] where !tally.title.isEmpty {
                names[channelKey] = tally.title
            }
        }
        let channels = taste.channelAffinity
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .compactMap { names[$0.key] }
            .prefix(limit)
        return TVTasteSummary(genres: Array(genres), channels: Array(channels))
    }
}
