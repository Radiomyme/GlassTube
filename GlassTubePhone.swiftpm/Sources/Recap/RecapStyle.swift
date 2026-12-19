import SwiftUI

/// Recap's own look: a night-sky gradient with white text, and soft colors for its charts, in
/// place of the brand red (which reads as an alert on long text).
enum RecapStyle {
    static let watching = Color(red: 0.62, green: 0.52, blue: 1.0)
    static let listening = Color(red: 0.36, green: 0.84, blue: 0.80)
    static let shorts = Color(red: 1.0, green: 0.52, blue: 0.70)

    /// The bars of the charts: violet into pink.
    static let barGradient = LinearGradient(
        colors: [watching, shorts], startPoint: .leading, endPoint: .trailing)
}

/// Deep indigo, violet and a touch of rose, slowly mixed: the background of Recap's headline
/// card and of the shortcut that opens it.
struct RecapBackdrop: View {
    var body: some View {
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.55, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: [
                Color(red: 0.10, green: 0.07, blue: 0.30), Color(red: 0.24, green: 0.12, blue: 0.52),
                Color(red: 0.45, green: 0.17, blue: 0.55),
                Color(red: 0.13, green: 0.10, blue: 0.40), Color(red: 0.36, green: 0.20, blue: 0.66),
                Color(red: 0.72, green: 0.30, blue: 0.56),
                Color(red: 0.06, green: 0.05, blue: 0.20), Color(red: 0.20, green: 0.12, blue: 0.42),
                Color(red: 0.50, green: 0.22, blue: 0.50),
            ]
        )
    }
}
