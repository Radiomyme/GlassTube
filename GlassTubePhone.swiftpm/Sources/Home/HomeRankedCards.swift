import GlassTubeKit
import SwiftUI

/// Top 10's cards: each video with its rank in large outlined figures on its left, the card
/// overlapping the figures' edge, as streaming services show their top tens.
struct RankedVideoCards: View {
    let videos: [Video]
    @Environment(PlayerPresenter.self) private var player
    @Environment(\.navigate) private var navigate
    /// The narrowest a card of another row gets (`HomeRowSection`): these are a little smaller.
    @ScaledMetric(relativeTo: .body) private var minimum: CGFloat = 280
    /// The row's width, its margins included.
    @State private var width: CGFloat = 0

    /// A ranked card's width beside another row's card's: room for the figures.
    private static let cardShare: CGFloat = 0.92
    private static let margin: CGFloat = 16

    /// 220 points on an iPhone, as many as before; wider in a wider window.
    private var cardWidth: CGFloat {
        guard width > 0 else { return 220 }
        return AdaptiveLayout.rowCardWidth(length: width - 2 * Self.margin, minimum: minimum) * Self.cardShare
    }

    var body: some View {
        let cardWidth = cardWidth
        let thumbnailHeight = cardWidth * 9 / 16
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 6) {
                ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                    Button {
                        player.open(video, navigate: navigate)
                    } label: {
                        HStack(alignment: .top, spacing: -RankNumeral.overlap(for: thumbnailHeight)) {
                            RankNumeral(rank: index + 1, height: thumbnailHeight)
                            VideoCard(video: video).frame(width: cardWidth)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .buttonStyle(.plain)
                    .cardHoverEffect()
                    .videoMenu(video)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Number \(index + 1): \(video.shownTitle)"))
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, Self.margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .onWidthChange { width = $0 }
    }
}

/// A rank in tall, heavy figures with an outline and the page's color inside, its foot level
/// with the thumbnail's.
struct RankNumeral: View {
    let rank: Int
    /// The thumbnail's height: the figures stand as tall.
    let height: CGFloat

    /// How far the card covers the figures.
    static func overlap(for height: CGFloat) -> CGFloat { height * 0.16 }

    var body: some View {
        let size = height * 1.32
        let lineWidth = max(1.5, height / 55)
        let figures = Text(verbatim: String(rank))  // verbatim: a number
            .font(.system(size: size, weight: .black, design: .default))
            .fontWidth(.condensed)
            .tracking(-size * 0.06)
        ZStack {
            ForEach(0..<12, id: \.self) { step in
                let angle = Double(step) / 12 * 2 * .pi
                figures.foregroundStyle(.secondary)
                    .offset(x: cos(angle) * lineWidth, y: sin(angle) * lineWidth)
            }
            figures.foregroundStyle(Color(uiColor: .systemBackground))
        }
        .drawingGroup()
        .fixedSize()
        // The figures' baseline at the thumbnail's foot: the line's descent hangs below it.
        .frame(height: height, alignment: .bottom)
        .offset(y: size * 0.16)
        // Tracking also narrows the last figure's advance: given back here.
        .padding(.trailing, size * 0.09)
        .accessibilityHidden(true)
    }
}
