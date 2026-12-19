import GlassTubeCore
import SwiftUI

// MARK: - TVFeaturedView
//
// The first screen of Home, like Popcorn Time's billboard: the featured video's artwork fills
// the screen (drawn by `TVHomeBackdrop`, behind the whole page), and its title, facts and
// summary sit bottom left with Play, Channel and Watch Later under them and the page dots on
// the right. Left from Play shows the previous video, Right from the last button the next.
// While the focus is here or in the tab bar the videos turn by themselves.
//
// Every piece has a fixed slot (pill, two lines of title, facts, two lines of summary): a
// short title never moves the buttons, and the focus stays where it was as the pages turn.

struct TVFeaturedView: View {
    let items: [FeaturedVideo]
    @Binding var index: Int
    let onPlay: (Video) -> Void
    /// Focus moved into the featured area (the Home screen scrolls back to the top).
    var onFocusEnter: () -> Void = {}
    /// A player is open over Home, or the focus is in the rows: the videos don't turn.
    var isPaused = false
    /// Home's focus scope: Play is where the focus goes when it comes into Home.
    var focusScope: Namespace.ID?

    /// The first screen, less the peek of the first row under it.
    static let height: CGFloat = 860
    private static let autoAdvanceSeconds: Double = 10

    private struct Clock: Hashable {
        let index: Int
        let isPaused: Bool
    }

    private enum Target: Hashable { case play, channel, later }

    @FocusState private var focus: Target?
    /// The way the last page turn went: the new text comes in from that side.
    @State private var turn: Int = 1
    /// How far the current page is through its time on screen, 0...1 (drawn in its dot).
    @State private var progress: CGFloat = 0
    @Environment(\.displayScale) private var displayScale
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.openChannel) private var openChannel
    @Environment(TVCardPresenter.self) private var presenter: TVCardPresenter?

    private var current: FeaturedVideo? {
        items.isEmpty ? nil : items[min(index, items.count - 1)]
    }

    var body: some View {
        if let current {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .bottomLeading) {
                    info(current)
                        .id(current.video.id)
                        .transition(
                            .asymmetric(
                                insertion: .offset(x: CGFloat(turn) * 60).combined(with: .opacity),
                                removal: .offset(x: CGFloat(-turn) * 30).combined(with: .opacity)))
                }
                .frame(height: 400, alignment: .bottomLeading)
                actionRow(current)
                    .padding(.top, 36)
            }
            .padding(.horizontal, GlassTubeTheme.sideInset)
            .padding(.bottom, 40)
            .frame(height: Self.height, alignment: .bottomLeading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: 0.5), value: current.video.id)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.homeFeatured)
            .onChange(of: focus) { old, new in
                guard old == nil, let new else { return }
                onFocusEnter()
                // Coming into the billboard (from the tab bar or the rows), the focus goes to
                // Play, whichever button is nearest.
                if new != .play { focus = .play }
            }
            // A new timer for every page, so a page turned by hand gets its full time too.
            .task(id: Clock(index: index, isPaused: isPaused)) {
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { progress = 0 }
                guard !isPaused, items.count > 1 else { return }
                withAnimation(.linear(duration: Self.autoAdvanceSeconds)) { progress = 1 }
                try? await Task.sleep(for: .seconds(Self.autoAdvanceSeconds))
                guard !Task.isCancelled else { return }
                step(by: 1)
            }
            // The pages on either side are decoded ahead, so a turn fades image to image.
            .task(id: index) { await preloadNeighbours() }
            .onChange(of: items.map(\.video.id)) { _, _ in index = 0 }
        }
    }

    // MARK: - Text

    private func info(_ item: FeaturedVideo) -> some View {
        let video = item.video
        return VStack(alignment: .leading, spacing: 0) {
            // The pill sits right on the title, one line or two: the pair is pinned to the
            // bottom of its slot, so the facts and buttons under it never move.
            VStack(alignment: .leading, spacing: 14) {
                pills(item)
                VideoTitle(video: video)
                    .font(GlassTubeTheme.Font.heroTitle)
                    .foregroundStyle(GlassTubeTheme.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.55), radius: 14, y: 4)
                    .frame(maxWidth: 1250, alignment: .leading)
            }
            .frame(height: 238, alignment: .bottomLeading)
            Text(facts(video))
                .font(GlassTubeTheme.Font.metadata)
                .foregroundStyle(GlassTubeTheme.primaryText.opacity(0.88))
                .lineLimit(1)
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .frame(height: 40, alignment: .leading)
                .padding(.top, 16)
            Text(summary(video))
                .font(GlassTubeTheme.Font.body)
                .lineSpacing(4)
                .foregroundStyle(GlassTubeTheme.primaryText.opacity(0.85))
                .lineLimit(2)
                .shadow(color: .black.opacity(0.55), radius: 8, y: 2)
                .frame(maxWidth: 960, alignment: .topLeading)
                .frame(height: 84, alignment: .topLeading)
                .padding(.top, 12)
        }
        .accessibilityElement(children: .combine)
    }

    private func pills(_ item: FeaturedVideo) -> some View {
        HStack(spacing: 12) {
            switch item.source {
            case .subscription:
                GlassTubePill(text: String(localized: "New"), emphasized: true)
                Text(item.video.channelTitle)
                    .font(GlassTubeTheme.Font.bodyEmphasis)
                    .foregroundStyle(GlassTubeTheme.primaryText.opacity(0.9))
                    .lineLimit(1)
            case .recommended:
                GlassTubePill(text: String(localized: "Recommended"))
            }
            if item.video.isLive {
                GlassTubePill(
                    text: String(localized: "Live"), systemImage: "dot.radiowaves.left.and.right", emphasized: true)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
    }

    // MARK: - Buttons

    private func actionRow(_ item: FeaturedVideo) -> some View {
        let video = item.video
        let channelId = VideoChannelStore.shared.channelId(of: video) ?? video.channelId
        return HStack(alignment: .center, spacing: 30) {
            Button {
                onPlay(video)
            } label: {
                Label("Play", systemImage: AppSymbol.play)
                    .font(GlassTubeTheme.Font.bodyEmphasis)
            }
            .buttonStyle(GlassTubePrimaryButtonStyle())
            .focused($focus, equals: .play)
            .modifier(PrefersDefaultFocus(scope: focusScope))
            .contextMenu { VideoActionsMenu(video: video, context: .featured) }
            .accessibilityIdentifier(AccessibilityID.homeFeaturedPlay)

            if let openChannel, let channelId, !channelId.isEmpty {
                Button {
                    openChannel(channelId)
                } label: {
                    Label("Channel", systemImage: AppSymbol.personRectangle)
                        .font(GlassTubeTheme.Font.bodyEmphasis)
                }
                .buttonStyle(GlassTubePrimaryButtonStyle())
                .focused($focus, equals: .channel)
            }

            if auth.isSignedIn {
                let saved = WatchLaterMembershipStore.shared.contains(video.id)
                Button {
                    saveToWatchLater(video)
                } label: {
                    Label(
                        saved ? "In Watch Later" : "Watch Later",
                        systemImage: saved ? "checkmark" : "plus"
                    )
                    .font(GlassTubeTheme.Font.bodyEmphasis)
                }
                .buttonStyle(GlassTubePrimaryButtonStyle())
                .focused($focus, equals: .later)
                .disabled(saved)
            }

            Spacer(minLength: 40)
            pageDots
        }
        .focusSection()
        .loadsChannelForMenu(of: video, isFocused: focus != nil)
        .onMoveCommand { direction in
            switch (direction, focus) {
            case (.left, .play?): step(by: -1)
            case (.right, lastTarget?): step(by: 1)
            default: break
            }
        }
    }

    /// The rightmost button: Right from it turns the page.
    private var lastTarget: Target {
        if auth.isSignedIn { return .later }
        if let current, openChannel != nil,
            (VideoChannelStore.shared.channelId(of: current.video) ?? current.video.channelId)?.isEmpty == false
        {
            return .channel
        }
        return .play
    }

    /// Which video is shown: a longer dot among the others, filling up until the next page
    /// (full while the pages are paused).
    private var pageDots: some View {
        HStack(spacing: 10) {
            ForEach(items.indices, id: \.self) { page in
                let isCurrent = page == index
                Capsule()
                    .fill(Color.white.opacity(0.34))
                    .overlay(alignment: .leading) {
                        if isCurrent {
                            Capsule()
                                .fill(Color.white.opacity(0.95))
                                .frame(width: isPaused ? 44 : max(10, 44 * progress))
                        }
                    }
                    .frame(width: isCurrent ? 44 : 10, height: 10)
                    .clipShape(Capsule())
            }
        }
        .shadow(color: .black.opacity(0.4), radius: 5, y: 1)
        .opacity(items.count > 1 ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: index)
        .animation(.easeInOut(duration: 0.3), value: isPaused)
        .accessibilityHidden(true)
    }

    // MARK: - Actions

    private func step(by offset: Int) {
        guard items.count > 1 else { return }
        turn = offset < 0 ? -1 : 1
        withAnimation(.easeInOut(duration: 0.5)) {
            index = (index + offset + items.count) % items.count
        }
    }

    private func preloadNeighbours() async {
        guard items.count > 1 else { return }
        let pixels = Int((TVHomeBackdrop.maxPointSize * displayScale).rounded(.up))
        for offset in [1, -1] {
            let video = items[(index + offset + items.count) % items.count].video
            for url in TVHomeBackdrop.artworkURLs(video) {
                guard !Task.isCancelled else { return }
                if await ThumbnailLoader.shared.image(url, maxPixelSize: pixels) != nil { break }
            }
        }
    }

    private func saveToWatchLater(_ video: Video) {
        let presenter = presenter
        Task {
            do {
                try await WatchLaterMembershipStore.shared.save(video, api: api)
                presenter?.notify(String(localized: "Saved to Watch Later"), detail: video.title)
            } catch {
                presenter?.notify(
                    String(localized: "Could Not Save"), detail: error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Text

    private func facts(_ video: Video) -> String {
        [
            video.channelTitle,
            video.localizedAge ?? "",
            video.formattedDuration,
            video.localizedViewCount,
        ]
        .filter { !$0.isEmpty }
        .joined(separator: "  ·  ")
    }

    /// The first lines of the description, without links and hashtags.
    private func summary(_ video: Video) -> String {
        let lines = (video.description ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                !line.isEmpty && !line.contains("http") && !line.hasPrefix("#") && !line.hasPrefix("►")
            }
        return lines.prefix(3).joined(separator: " ")
    }
}

// MARK: - TVHomeBackdrop

/// The artwork behind the whole Home page: the featured video's at the top, the focused card's
/// once the focus is in the rows (dimmer there, so the cards stay first). A new image fades in
/// over the old one. Plain shading on the image keeps the text legible, no glass.
struct TVHomeBackdrop: View {
    let video: Video?
    /// The focus is in the rows.
    let dimmed: Bool

    var body: some View {
        ZStack {
            GlassTubeTheme.background
            if let video {
                artwork(video)
                    .id(video.id)
                    .transition(.opacity)
            }
            // Top: under the tab bar (and over the black bars some thumbnails have). Left: under
            // the text. Bottom: into the page's black.
            LinearGradient(
                stops: [
                    .init(color: GlassTubeTheme.background.opacity(0.85), location: 0),
                    .init(color: .clear, location: 0.28),
                ],
                startPoint: .top, endPoint: .bottom)
            LinearGradient(
                stops: [
                    .init(color: GlassTubeTheme.background.opacity(0.92), location: 0),
                    .init(color: GlassTubeTheme.background.opacity(0.7), location: 0.35),
                    .init(color: GlassTubeTheme.background.opacity(0.25), location: 0.62),
                    .init(color: .clear, location: 0.82),
                ],
                startPoint: .leading, endPoint: .trailing)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.35),
                    .init(color: GlassTubeTheme.background.opacity(0.7), location: 0.7),
                    .init(color: GlassTubeTheme.background, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            GlassTubeTheme.background
                .opacity(dimmed ? 0.55 : 0)
        }
        .animation(.easeInOut(duration: 0.6), value: video?.id)
        .animation(.easeInOut(duration: 0.4), value: dimmed)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    static let maxPointSize: CGFloat = 1920

    /// The largest image that exists, the feed's own thumbnail last.
    static func artworkURLs(_ video: Video) -> [URL] {
        ([video.maxResThumbnailURL].compactMap { $0 } + video.highResThumbnailFallbackURLs
            + [video.thumbnailURL].compactMap { $0 }).uniqued()
    }

    private func artwork(_ video: Video) -> some View {
        GeometryReader { proxy in
            DriftingArtwork(urls: Self.artworkURLs(video), still: dimmed)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
        .ignoresSafeArea()
    }
}

/// `prefersDefaultFocus` in a scope that may be missing.
private struct PrefersDefaultFocus: ViewModifier {
    let scope: Namespace.ID?

    func body(content: Content) -> some View {
        if let scope {
            content.prefersDefaultFocus(true, in: scope)
        } else {
            content
        }
    }
}

/// The backdrop image, slowly closing in while it is shown (as on Apple TV's own billboards).
private struct DriftingArtwork: View {
    let urls: [URL]
    /// The focus is in the rows: no movement behind the cards.
    let still: Bool

    @State private var zoomed = false

    var body: some View {
        ThumbnailImage(urls: urls, maxPointSize: TVHomeBackdrop.maxPointSize) { _ in
            GlassTubeTheme.background
        }
        .scaleEffect(zoomed && !still ? 1.07 : 1.0, anchor: .center)
        .animation(still ? .easeOut(duration: 0.8) : .linear(duration: 14), value: zoomed && !still)
        .onAppear { zoomed = true }
    }
}
