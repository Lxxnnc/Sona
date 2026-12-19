// Inline Song Info & Credits sub-panel displaying track metadata, YouTube stats, credits, and audio details.
import BitChordCore
import Downloads
import SwiftUI
import Theming
import UIKit

/// Inline panel in ``SongActionsSheet`` showing track metadata, stats, credits, and local audio specs.
struct SongInfoPanel: View {
    let song: Song
    let details: MediaDetails?
    let isLoading: Bool
    let isOffline: Bool
    var audioSpecs: DownloadedAudioSpecs?
    var sourceLabel: String?
    var accent: Color
    var labelColor: Color
    var valueColor: Color
    var dividerColor: Color
    let onBack: () -> Void

    @State private var copiedField: String?
    @State private var expandDescription = false

    private var resolvedTitle: String {
        nonEmpty(details?.title) ?? song.title
    }

    private var resolvedArtist: String {
        if !song.artist.isEmpty { return song.artist }
        return nonEmpty(details?.artist) ?? ""
    }

    private var resolvedAlbum: String? {
        nonEmpty(details?.album) ?? nonEmpty(song.albumName)
    }

    private var shareURLText: String? {
        guard !isOffline, !song.videoId.isEmpty else { return nil }
        return DetailText.shareURL(videoId: song.videoId)?.absoluteString
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetPanelHeader(
                title: "Song Info & Credits",
                subtitle: resolvedArtist.isEmpty ? nil : resolvedArtist,
                onBack: onBack
            )
            SheetDivider(color: dividerColor)

            VStack(alignment: .leading, spacing: 14) {
                if hasHighlightPills {
                    highlightPillsRow
                }

                if isLoading && details == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading credits & stats…")
                            .font(SonaFont.text(.caption))
                            .foregroundStyle(labelColor)
                    }
                }

                metadataCard

                if let credits = details?.credits, !credits.isEmpty {
                    creditsCard(credits)
                }

                if let audioSpecs {
                    infoCard(title: "Audio File") {
                        AudioSpecsDetailRows(
                            specs: audioSpecs,
                            sourceLabel: sourceLabel,
                            labelColor: labelColor,
                            valueColor: valueColor
                        )
                    }
                }

                if let description = nonEmpty(details?.description) {
                    descriptionCard(description)
                }
            }
            .padding(.horizontal, AppTheme.gutter)
            .padding(.vertical, 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.songInfo")
    }

    private var hasHighlightPills: Bool {
        nonEmpty(details?.viewCount) != nil
            || nonEmpty(details?.likeCount) != nil
            || nonEmpty(details?.year) != nil
            || audioSpecs != nil
            || song.isExplicit == true
    }

    private var highlightPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let views = nonEmpty(details?.viewCount) {
                    statPill(symbol: "eye.fill", text: views)
                }
                if let likes = nonEmpty(details?.likeCount) {
                    statPill(symbol: "hand.thumbsup.fill", text: likes)
                }
                if let year = nonEmpty(details?.year) {
                    statPill(symbol: "calendar", text: year)
                }
                if song.isExplicit == true {
                    statPill(symbol: "e.square.fill", text: "Explicit")
                }
                if let audioSpecs {
                    QualityTierBadge(tier: audioSpecs.tier, label: audioSpecs.shortBadge ?? audioSpecs.tier.shortLabel)
                }
            }
        }
    }

    private func statPill(symbol: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(SonaFont.text(.caption2, weight: .semibold))
                .foregroundStyle(accent)
            Text(text)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.08), in: Capsule())
    }

    private var metadataCard: some View {
        infoCard(title: "Details") {
            VStack(spacing: 8) {
                detailRow("Title", resolvedTitle)
                if !resolvedArtist.isEmpty {
                    detailRow("Artist", resolvedArtist)
                }
                if let channel = nonEmpty(details?.artist),
                   !channel.isEmpty,
                   channel.caseInsensitiveCompare(resolvedArtist) != .orderedSame {
                    detailRow("Channel", channel)
                }
                if let album = resolvedAlbum {
                    detailRow("Album", album)
                }
                if let date = nonEmpty(details?.publishDate) ?? nonEmpty(details?.year) {
                    detailRow("Released", date)
                }
                if let duration = nonEmpty(song.durationText) {
                    detailRow("Duration", duration)
                }
                if let subscribers = nonEmpty(details?.subscriberCount) {
                    detailRow("Subscribers", subscribers)
                }
                detailRow("Type", song.isVideo ? "Music Video" : (isOffline ? "Local Audio" : "Song"))
                if !isOffline, !song.videoId.isEmpty {
                    copyableRow(id: "videoId", label: "Video ID", value: song.videoId, copyText: song.videoId)
                }
                if let shareURLText {
                    copyableRow(id: "shareUrl", label: "Link", value: "music.youtube.com", copyText: shareURLText)
                }
                if let provider = nonEmpty(details?.provider) {
                    detailRow("Provider", provider)
                }
                if let copyright = nonEmpty(details?.copyright) {
                    detailRow("Copyright", copyright)
                }
            }
        }
    }

    private func creditsCard(_ credits: [MediaCredit]) -> some View {
        infoCard(title: "Credits") {
            VStack(spacing: 8) {
                ForEach(Array(credits.enumerated()), id: \.offset) { _, credit in
                    detailRow(credit.role, credit.value)
                }
            }
        }
    }

    private func descriptionCard(_ text: String) -> some View {
        infoCard(
            title: "Description",
            trailingActionTitle: copiedField == "description" ? "Copied" : "Copy",
            trailingAction: { copyValue(text, id: "description") }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(SonaFont.text(.caption))
                    .foregroundStyle(valueColor.opacity(0.9))
                    .lineLimit(expandDescription ? nil : 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)

                if text.count > 180 || text.split(separator: "\n").count > 5 {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            expandDescription.toggle()
                        }
                    } label: {
                        Text(expandDescription ? "Show less" : "Show more")
                            .font(SonaFont.text(.caption, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func infoCard<Content: View>(
        title: String,
        trailingActionTitle: String? = nil,
        trailingAction: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title.uppercased())
                    .font(SonaFont.text(.caption2, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(labelColor)
                Spacer()
                if let trailingActionTitle, let trailingAction {
                    Button(action: trailingAction) {
                        Text(trailingActionTitle)
                            .font(SonaFont.text(.caption2, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            content()
        }
        .padding(12)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(SonaFont.text(.caption))
                .foregroundStyle(labelColor)
            Spacer(minLength: 8)
            Text(value)
                .font(SonaFont.text(.caption, weight: .semibold))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
    }

    private func copyableRow(id: String, label: String, value: String, copyText: String) -> some View {
        Button {
            copyValue(copyText, id: id)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(label)
                    .font(SonaFont.text(.caption))
                    .foregroundStyle(labelColor)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text(copiedField == id ? "Copied" : value)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(copiedField == id ? accent : valueColor)
                    Image(systemName: copiedField == id ? "checkmark" : "doc.on.doc")
                        .font(SonaFont.text(.caption2, weight: .semibold))
                        .foregroundStyle(copiedField == id ? accent : labelColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func copyValue(_ text: String, id: String) {
        UIPasteboard.general.string = text
        Haptics.shared.play(.select)
        copiedField = id
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
