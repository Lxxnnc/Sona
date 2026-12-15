import BitChordCore
import SwiftUI

// Ports the song row of ui/components/Common.kt (SongRow, ExplicitSongTitle) and the swipe-to-
// queue plumbing MainActivity.kt gave every list.

/// One track in a list: artwork (or a track number), title with the explicit badge, artist, and a
/// More button. Long-press opens the song actions sheet; a horizontal swipe queues the track (play
/// next or add to queue, per the setting); the playing track is highlighted.
struct SongRow: View {
    let song: Song
    /// Shown instead of the artwork on album pages (the track number).
    var number: Int?
    /// Replaces the artist line (e.g. "Song • Artist • 3:20" on search results).
    var subtitle: String?
    /// Whether the swipe queues the row. Off on the queue panel itself.
    var swipeToQueue = true
    /// Shows `song.sourceQuality` inline ahead of the subtitle (Addon search rows).
    var showSourceQuality = false
    /// Dims rows blocked by the active Wi-Fi/cellular audio quality ceiling.
    var isBlocked = false
    /// Optional swipe override (blocked addon rows explain the quality block instead of queueing).
    var onSwipeToQueue: (() -> Void)? = nil
    let onTap: () -> Void

    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        let isCurrent = player.currentSong?.isSameTrackAs(song) == true
        let subtitleText = subtitle ?? song.artist
        HStack(spacing: 12) {
            leading(isCurrent: isCurrent)
            VStack(alignment: .leading, spacing: 2) {
                ExplicitSongTitle(song: song, font: AppTheme.Typeface.title, color: isCurrent ? .accentColor : .primary)
                subtitleRow(subtitleText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let duration = song.durationText, !duration.isEmpty, subtitle == nil {
                Text(duration)
                    .font(AppTheme.Typeface.bodySmall.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            MenuAnchorButton(showsPreviewCard: false) {
                Haptics.shared.play(.tap)
                router.present(.songActions(song))
            } label: {
                Image(systemName: AppSymbol.more)
                    .font(AppFont.sized(16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.more)
        }
        .padding(.horizontal, AppTheme.gutter)
        .padding(.vertical, 6)
        .opacity(isBlocked ? 0.42 : 1)
        .heldContextTrigger(showsPreviewCard: true, squeezeScale: 0.97, onTap: onTap) {
            Haptics.shared.play(.tap)
            router.present(.songActions(song))
        }
        .modifier(SwipeToQueue(enabled: swipeToQueue, playNext: player.settings.swipeToPlayNext) {
            if let onSwipeToQueue {
                onSwipeToQueue()
            } else {
                player.queueFromSwipe(song)
            }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("songRow")
        .accessibilityAction(named: Text(player.settings.swipeToPlayNext ? L10n.playNext : L10n.addToQueue)) {
            player.queueFromSwipe(song)
        }
    }

    @ViewBuilder
    private func subtitleRow(_ text: String) -> some View {
        let quality = showSourceQuality ? SourceQualityBadgeInfo(quality: song.sourceQuality) : nil
        HStack(spacing: 4) {
            if let quality {
                Image(systemName: quality.symbol)
                    .font(AppFont.text(.caption2, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(quality.label)
                    .font(AppTheme.Typeface.bodySmall)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                if !text.isEmpty {
                    Text("·")
                        .font(AppTheme.Typeface.bodySmall)
                        .foregroundStyle(.secondary)
                }
            }
            Text(text)
                .font(AppTheme.Typeface.bodySmall)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func leading(isCurrent: Bool) -> some View {
        if let number {
            ZStack {
                if isCurrent {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text("\(number)")
                        .font(AppTheme.Typeface.bodySmall.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28)
        } else {
            ArtworkImage(song: song, pixels: ArtworkSize.row)
                .frame(width: 48, height: 48)
                .overlay {
                    if isCurrent {
                        RoundedRectangle(cornerRadius: AppTheme.artCorner, style: .continuous).fill(.black.opacity(0.35))
                        Image(systemName: "waveform")
                            .foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    }
                }
        }
    }
}

private struct SourceQualityBadgeInfo {
    let symbol: String
    let label: String

    init?(quality: SourceQuality?) {
        switch quality {
        case .dolby:
            symbol = "dot.radiowaves.left.and.right"
            label = "Dolby Atmos"
        case .hiRes:
            symbol = "waveform"
            label = L10n.hiResLossless
        case .lossless:
            symbol = "waveform"
            label = L10n.lossless
        case .high:
            symbol = "headphones"
            label = L10n.highQuality
        case .low, nil:
            return nil
        }
    }
}

/// A title with YouTube Music's "E" badge when the track is explicit (Common.kt's
/// ExplicitSongTitle).
struct ExplicitSongTitle: View {
    let song: Song
    var font: Font = AppTheme.Typeface.title
    var color: Color = .primary

    var body: some View {
        HStack(spacing: 4) {
            Text(song.title)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(1)
            if song.isExplicit == true {
                Image(systemName: AppSymbol.explicit)
                    .font(AppFont.text(.caption2))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Explicit")
            }
        }
    }
}

/// Swipe a row sideways to queue it: the row follows the finger, the queue glyph appears behind it,
/// and letting go past the threshold queues the track (MainActivity's swipe-to-queue). Works in any
/// container, not only a List, and ignores mostly vertical drags so scrolling is untouched.
struct SwipeToQueue: ViewModifier {
    let enabled: Bool
    let playNext: Bool
    let action: () -> Void

    static let threshold: CGFloat = 80
    @State private var offset: CGFloat = 0
    @State private var armed = false
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(x: offset)
                .background(alignment: .leading) {
                    if offset > 4 {
                        Image(systemName: playNext ? AppSymbol.playNext : AppSymbol.addToQueue)
                            .font(AppFont.sized(20, weight: .semibold))
                            .foregroundStyle(armed ? Color.accentColor : .secondary)
                            .padding(.leading, AppTheme.gutter)
                            .scaleEffect(armed ? 1.15 : 1)
                    }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { value in
                            let dx = value.translation.width
                            guard dx > 0, abs(dx) > abs(value.translation.height) * 1.5 else {
                                if dx <= 0, offset != 0 || armed {
                                    armed = false
                                    offset = 0
                                }
                                return
                            }
                            offset = min(dx, Self.threshold * 1.4)
                            let nowArmed = dx >= Self.threshold
                            if nowArmed != armed {
                                armed = nowArmed
                                if nowArmed { Haptics.shared.play(.tick) }
                            }
                        }
                        .onEnded { _ in
                            if armed {
                                Haptics.shared.play(.select)
                                action()
                            }
                            armed = false
                            withAnimation(.spring(duration: 0.3)) { offset = 0 }
                        }
                )
                .onChange(of: dragging) { _, now in
                    guard !now else { return }
                    armed = false
                    withAnimation(.spring(duration: 0.3)) { offset = 0 }
                }
        } else {
            content
        }
    }
}
