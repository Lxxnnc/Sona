import BitChordCore
import SwiftUI

/// The record that slides out from behind an album's sleeve: the cover cut to a disc, a ring of
/// light on the edge, and a silver hub with the spindle hole.
struct VinylDisc: View {
    let artwork: String?
    let diameter: CGFloat

    var body: some View {
        ZStack {
            ArtworkImage(artwork, pixels: ArtworkSize.header, cornerRadius: 0, onLoadFailure: {})
                .frame(width: diameter, height: diameter)
                .clipShape(Circle())
            Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.28)], center: .center,
                                         startRadius: diameter * 0.3, endRadius: diameter / 2))
            Circle().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08), .white.opacity(0.4)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1.5
            )
            Circle()
                .fill(AngularGradient(colors: [.white.opacity(0.92), .gray.opacity(0.6), .white.opacity(0.85),
                                               .gray.opacity(0.5), .white.opacity(0.92)], center: .center))
                .frame(width: diameter * 0.25)
                .overlay(Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1))
            Circle().fill(.black.opacity(0.88)).frame(width: diameter * 0.11)
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .accessibilityHidden(true)
    }
}

/// A square cover with its record half out to the right. `side` is the cover; the whole thing is
/// 1.465 times as wide, and slides the record out once the page has settled.
struct VinylSleeve<Cover: View>: View {
    let artwork: String?
    let side: CGFloat
    @ViewBuilder let cover: () -> Cover
    @State private var out = false

    var body: some View {
        let diameter = side * 0.93
        ZStack(alignment: .leading) {
            VinylDisc(artwork: artwork, diameter: diameter)
                .offset(x: out ? side * 0.535 : side * 0.12)
            cover()
        }
        .frame(width: side * 1.465, height: side, alignment: .leading)
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation(.spring(response: 0.7, dampingFraction: 0.78)) { out = true }
        }
    }
}
