import BitChordCore
import SwiftUI

/// The unfiltered search's headline when the best hit is an artist: a round photo, the name, and a
/// round Play button on a soft card.
struct ArtistTopResultCard: View {
    let item: BrowseItem
    let onOpen: () -> Void
    /// What the card's Play button shows: pause bars while this artist's queue is playing.
    var isPlaying = false
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            CroppedArtwork(raw: item.thumbnailUrl, pixels: 480, width: 104, cornerRadius: 52, placeholderSymbol: AppSymbol.artist)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(SonaFont.sized(24, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(L10n.artists.singularArtistLabel)
                    .font(BrowseFont.body)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Haptics.shared.play(.resume)
                onPlay()
            } label: {
                Image(systemName: isPlaying ? AppSymbol.pause : AppSymbol.play)
                    .font(SonaFont.sized(20, weight: .bold))
                    .contentTransition(.symbolEffect(.replace.downUp.byLayer))
                    .foregroundStyle(.black)
                    .frame(width: 54, height: 54)
                    .background(Color.white, in: Circle())
            }
            .animation(.smooth(duration: 0.3), value: isPlaying)
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? L10n.pause : L10n.play)
            .accessibilityIdentifier("search.topArtist.play")
        }
        .padding(14)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, BrowseMetrics.gutter)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.topArtist")
    }
}

private extension String {
    /// "Artists" → "Artist": the card says what it is, not how many.
    var singularArtistLabel: String { hasSuffix("s") ? String(dropLast()) : self }
}

/// Albums or playlists as a sideways row of big covers.
struct SearchCoverShelf: View {
    let title: String
    let items: [BrowseItem]
    let onOpen: (BrowseItem) -> Void
    var onMenu: ((BrowseItem) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(SonaFont.sized(22, weight: .bold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, BrowseMetrics.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: 0) {
                            CroppedArtwork(raw: item.thumbnailUrl, pixels: 480, width: 168, cornerRadius: 12,
                                           placeholderSymbol: AppSymbol.album)
                            Text(item.title)
                                .font(BrowseFont.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.top, 8)
                            Text(item.subtitle.trimmingCharacters(in: .whitespaces).isEmpty ? BrowseResultRow.typeLabel(item.type) : item.subtitle)
                                .font(BrowseFont.body)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 168, alignment: .leading)
                        .heldContextTrigger(enabled: onMenu != nil, onTap: { onOpen(item) }, onHold: onMenu.map { menu in { menu(item) } })
                        .accessibilityAddTraits(.isButton)
                    }
                }
                .padding(.horizontal, BrowseMetrics.gutter)
            }
            .scrollClipDisabled()
        }
        .padding(.top, 18)
        .padding(.bottom, 4)
    }
}

/// A wash of the top result's colour that fades into black behind the first screen of results.
struct SearchTintBackground: View {
    let artwork: String?

    var body: some View {
        ArtworkPaletteReader(artwork: artwork) { palette in
            LinearGradient(
                colors: [palette.wash.color.opacity(0.85), palette.background.color.opacity(0.35), .clear],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 520)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        }
    }
}
