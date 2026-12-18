import Observation
import SmartTubeCore
import SwiftUI

// MARK: - AppServices
//
// The composition root: the app's shared InnerTubeAPI, its stores and the view models that live
// as long as the app. Built once by the app entry and handed to the views through the
// environment (`appServices(_:)`), so no screen builds its own client. A screen's own view
// model (Library, Channel, Playlist) is built once by the screen, from this `api`.
// The local profile (history, Recap, votes, genres) and what writes its texts live here too.

@MainActor
@Observable
public final class AppServices {
    /// The one signed-in client every screen and the player use.
    public let api: InnerTubeAPI
    public let auth: AuthService
    public let settings: SettingsStore
    public let search: SearchViewModel
    public let home: TVHomeFeedViewModel
    /// The device's own picture of the user: Recap statistics, local votes, channel genres.
    public let profile: LocalProfile
    /// What writes Recap's text, the "Because you watch" lines and refines the genres.
    public let intelligence: TasteIntelligenceProvider

    public init() {
        UserDefaultsSizeWatch.logFootprint()
        let settings = SettingsStore()
        let api = InnerTubeAPI(authToken: nil)
        let auth = AuthService()
        // A signed-in request that comes back 401 gets one refresh and one retry.
        Task { await api.setTokenRefresher { await auth.refreshAfterUnauthorized(rejecting: $0) } }
        // Prefetching uses this same client, so its requests are signed in and refreshed too.
        Task { await VideoPreloadCache.shared.configure(api: api) }
        self.api = api
        self.auth = auth
        self.settings = settings
        search = SearchViewModel(api: api)
        let profile = LocalProfile.shared
        let intelligence = TasteIntelligenceProvider(enabled: settings.settings.appleIntelligenceEnabled)
        self.profile = profile
        self.intelligence = intelligence
        home = TVHomeFeedViewModel(api: api, profile: profile, chartDefaults: .standard)
        home.becauseLineWriter = { [intelligence] rows in
            // Cheap, and the model may have finished downloading since the last check. If it
            // did, the status change has Home write the rows again (`forgetWrittenSubtitles`):
            // this write leaves them to it instead of asking the model twice.
            let status = intelligence.status
            intelligence.refresh()
            guard intelligence.status == status else { return [:] }
            let queries = rows.map {
                BecauseQuery(rowID: $0.rowID, channelTitle: $0.channelTitle, candidateTitles: $0.videos.map(\.title))
            }
            return await intelligence.active.becauseLines(queries, locale: .appLanguage)
        }
    }

    /// Refines the channel genres with the on-device model, at most once a day (Home's and
    /// Recap's `.task`). Nothing is learned with Watch History or "Learn From What I Watch" off.
    public func refineGenresIfDue() async {
        guard Self.learnsGenres(settings.settings) else { return }
        intelligence.refresh()
        await ChannelGenreRefiner.refineIfDue(profile: profile, intelligence: intelligence.active)
    }

    /// Genres are learned only with Watch History on and "Learn From What I Watch" on.
    static func learnsGenres(_ settings: AppSettings) -> Bool {
        settings.historyState == .enabled && settings.personalizationEnabled
    }

    /// The signed-in account changed (or its token was refreshed).
    func authTokenChanged(_ token: String?) async {
        await api.setAuthToken(token)
        if token != nil { await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
    }

    /// Another account, or none (`AuthService.accountGeneration`). The feeds hear of it only
    /// once the API sends the new token, or they would reload with the old one.
    func accountChanged() async {
        // The local profile (history, Recap, votes, genres) is device data: never reset it here.
        let token = auth.accessToken
        await api.setAuthToken(token)
        SubscriptionStateStore.shared.reset()
        WatchLaterMembershipStore.shared.reset()
        // Cached like status and tracking URLs belong to the previous account.
        await VideoPreloadCache.shared.evictAuthSensitiveData()
        NotificationCenter.default.post(name: .accountDidChange, object: nil, userInfo: ["signedIn": token != nil])
        if token != nil { await SubscriptionStateStore.shared.loadListIfNeeded(api: api) }
    }
}

extension View {
    /// Puts the app's services into the environment of everything below.
    public func appServices(_ services: AppServices) -> some View {
        environment(services)
            .environment(services.auth)
            .environment(services.settings)
            .environment(services.search)
            .environment(services.home)
            .environment(services.profile)
            .environment(services.intelligence)
            .environment(\.innerTubeAPI, services.api)
            .onChange(of: services.auth.accessToken, initial: true) { _, token in
                Task { await services.authTokenChanged(token) }
            }
            .onChange(of: services.auth.accountGeneration) {
                Task { await services.accountChanged() }
            }
            .onChange(of: services.settings.settings.appleIntelligenceEnabled, initial: true) { _, enabled in
                services.intelligence.update(enabled: enabled)
            }
            // Lines the model wrote don't outlive it: turned off, Home's "Because you watch" rows
            // lose them.
            .onChange(of: services.intelligence.status) { services.home.forgetWrittenSubtitles() }
            .modifier(IntelligenceRefreshOnActive(intelligence: services.intelligence))
    }
}

/// Rechecks Apple Intelligence each time the app comes to the foreground: it may have been
/// turned on in Settings, or its model downloaded, while the app was away.
private struct IntelligenceRefreshOnActive: ViewModifier {
    let intelligence: TasteIntelligenceProvider
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { _, phase in
            if phase == .active { intelligence.refresh() }
        }
    }
}
