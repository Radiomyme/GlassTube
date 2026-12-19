import GlassTubeCore
import SwiftUI

// MARK: - Top 10 cards
//
// A Top 10 card: the video's rank in large outlined figures on its left, the card overlapping
// the figures' edge, as streaming services show their top tens. Only the card takes focus.

struct TVRankedCard<Card: View>: View {
    let rank: Int
    /// The card's width: its thumbnail sets the figures' height.
    let cardWidth: CGFloat
    @ViewBuilder let card: Card

    var body: some View {
        let thumbnailHeight = cardWidth * 9 / 16
        HStack(alignment: .top, spacing: -thumbnailHeight * 0.16) {
            TVRankNumeral(rank: rank, height: thumbnailHeight)
            card.frame(width: cardWidth)
        }
    }
}

/// A rank in tall, heavy figures: dark inside, a light outline, its foot level with the
/// thumbnail's. Over the page's backdrop, so it lets a little of it through.
private struct TVRankNumeral: View {
    let rank: Int
    let height: CGFloat

    var body: some View {
        let size = height * 1.32
        let lineWidth = max(2, height / 60)
        let figures = Text(verbatim: String(rank))  // verbatim: a number
            .font(.system(size: size, weight: .black))
            .fontWidth(.condensed)
            .tracking(-size * 0.06)
        ZStack {
            ForEach(0..<12, id: \.self) { step in
                let angle = Double(step) / 12 * 2 * .pi
                figures.foregroundStyle(Color(white: 0.78))
                    .offset(x: cos(angle) * lineWidth, y: sin(angle) * lineWidth)
            }
            figures.foregroundStyle(.black)
        }
        .drawingGroup()
        .opacity(0.85)
        .fixedSize()
        // The figures' baseline at the thumbnail's foot: the line's descent hangs below it.
        .frame(height: height, alignment: .bottom)
        .offset(y: size * 0.16)
        // Tracking also narrows the last figure's advance: given back here.
        .padding(.trailing, size * 0.09)
        .accessibilityHidden(true)
    }
}
