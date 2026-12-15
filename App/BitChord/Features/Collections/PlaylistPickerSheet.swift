import BitChordCore
import SwiftUI
import Theming
import UIKit

/// Where a track goes: one of the account's playlists, or a new one (ports
/// ui/components/PlaylistPickerSheet.kt, with the callbacks MainActivity.kt wires into it).
///
/// Two panels in one sheet: creating a playlist here is nearly always in service of adding the track
/// that opened it, so the form comes back to the same place and the create request carries the
/// track. Opened with no tracks — the Library's New playlist tile — it goes straight to the form.
///
/// Playlists are ticked rather than picked: one track often belongs in more than one list, and a
/// sheet that closed on the first tap meant opening it again for each. The top-right checkmark
/// confirms every ticked playlist at once.
struct PlaylistPickerSheet: View {
    let songs: [Song]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var creating: Bool
    @State private var selection = PlaylistPickerSelection()
    @State private var searchQuery = ""

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }
    private var sheetBackground: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })
    }

    init(songs: [Song]) {
        self.songs = songs
        _creating = State(initialValue: songs.isEmpty)
    }

    var body: some View {
        Group {
            if creating {
                NewPlaylistForm(
                    onBack: songs.isEmpty ? nil : { creating = false },
                    onClose: close
                ) { title, privacy in
                    let activeStore = store
                    let seeds = songs
                    close()
                    Task { await activeStore.createPlaylist(title: title, privacy: privacy, songs: seeds) }
                }
            } else {
                picker
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(sheetBackground.ignoresSafeArea())
        .presentationDragIndicator(.hidden)
        .task { await store.loadPlaylists() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.playlistPicker")
        .inAppLayoutDirection()
    }

    private var picker: some View {
        let available = visiblePlaylists
        let displayed = filteredPlaylists(from: available)
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 0) {
            SheetTopBar(
                leadingSymbol: "xmark",
                leadingLabel: L10n.close,
                leadingIdentifier: "picker.close",
                onLeading: close,
                confirmLabel: selection.buttonTitle,
                confirmEnabled: !selection.isEmpty && !songs.isEmpty,
                confirmIdentifier: "picker.add",
                onConfirm: addTicked
            ) {
                Spacer(minLength: 0)
            }

            if songs.count > 1, let first = songs.first {
                SheetBatchHeader(
                    artwork: first.thumbnailUrl,
                    title: first.playbackSource ?? first.albumName ?? first.title,
                    subtitle: L10n.songCountPlural(songs.count)
                )
                SheetDivider(color: Color.primary.opacity(0.12))
            } else if let song = songs.first {
                SheetTrackHeader(song: song)
                SheetDivider(color: Color.primary.opacity(0.12))
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    SheetHeading(
                        text: (songs.isEmpty ? L10n.yourPlaylists : L10n.addToPlaylist)
                            .uppercased(with: LanguageBundle.locale)
                    )
                    SheetActionRow(symbol: AppSymbol.plus, label: L10n.newPlaylist, identifier: "picker.newPlaylist") {
                        creating = true
                    }
                    if store.playlistsLoading && available.isEmpty {
                        // Only while there is nothing to show: a refetch under a list already up
                        // would swap it for a spinner for no gain.
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    } else if available.isEmpty {
                        Text(L10n.noPlaylistsYet)
                            .font(CollectionsType.bodySmall)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 18)
                    } else {
                        PlaylistSearchField(text: $searchQuery)
                        if displayed.isEmpty {
                            Text(L10n.noPlaylistsMatch(trimmedQuery))
                                .font(CollectionsType.bodySmall)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 18)
                        } else {
                            ForEach(displayed) { playlist in
                                PlaylistRow(playlist: playlist, selected: selection.isTicked(playlist.playlistId)) {
                                    selection.toggle(playlist.playlistId)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var visiblePlaylists: [UserPlaylist] {
        store.playlists.filter { store.playlistOwned[$0.browseId] != false }
    }

    private func filteredPlaylists(from available: [UserPlaylist]) -> [UserPlaylist] {
        let needle = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return available }
        return available.filter { $0.title.localizedCaseInsensitiveContains(needle) }
    }

    /// One line for the whole batch, saying the outcome that matters most (MainActivity's `onAdd`).
    private func addTicked() {
        let activeStore = store
        let picked = selection.picked(from: visiblePlaylists)
        let adding = songs
        close()
        guard !adding.isEmpty else { return }
        Task {
            guard let result = await activeStore.addToPlaylists(picked, songs: adding) else { return }
            activeStore.notify(
                PlaylistBatchNotice.text(added: result.added, alreadyThere: result.alreadyThere, failed: result.failed),
                AppSymbol.playlistAdd
            )
        }
    }

    private func close() {
        model.router.dismissSheet()
        dismiss()
    }
}

/// The sheet's ticked rows, kept by playlist id so a refreshed list keeps its ticks
/// (PlaylistPickerSheet.kt's `selected`).
struct PlaylistPickerSelection: Equatable {
    private(set) var ticked: Set<String> = []

    init() {}

    var isEmpty: Bool { ticked.isEmpty }

    func isTicked(_ playlistId: String) -> Bool { ticked.contains(playlistId) }

    mutating func toggle(_ playlistId: String) {
        if ticked.contains(playlistId) {
            ticked.remove(playlistId)
        } else {
            ticked.insert(playlistId)
        }
    }

    /// "Add to playlist" until something is ticked, then the count.
    var buttonTitle: String {
        isEmpty ? L10n.addToPlaylist : L10n.addToPlaylistsCount(ticked.count)
    }

    /// The ticked playlists in the list's order — the order they are added in.
    func picked(from playlists: [UserPlaylist]) -> [UserPlaylist] {
        playlists.filter { isTicked($0.playlistId) }
    }
}

/// Leading back/close action on the left, checkmark confirmation on the right (PlaylistPickerSheet.kt's SheetTopBar).
private struct SheetTopBar<Title: View>: View {
    let leadingSymbol: String
    let leadingLabel: String
    let leadingIdentifier: String
    let onLeading: () -> Void
    let confirmLabel: String
    let confirmEnabled: Bool
    let confirmIdentifier: String
    let onConfirm: () -> Void
    @ViewBuilder let title: () -> Title

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onLeading) {
                Image(systemName: leadingSymbol)
                    .font(AppFont.sized(17, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(leadingLabel)
            .accessibilityIdentifier(leadingIdentifier)

            title()
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onConfirm) {
                Image(systemName: "checkmark")
                    .font(AppFont.sized(17, weight: .semibold))
                    .foregroundStyle(confirmEnabled ? Color.primary : Color.primary.opacity(0.28))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!confirmEnabled)
            .accessibilityLabel(confirmLabel)
            .accessibilityIdentifier(confirmIdentifier)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }
}

private struct SheetBatchHeader: View {
    let artwork: String?
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(artwork, pixels: ArtworkSize.row, cornerRadius: AppTheme.artCorner)
                .artworkFrame(52, cornerRadius: AppTheme.artCorner)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(CollectionsType.title)
                    .lineLimit(1)
                Text(subtitle)
                    .font(CollectionsType.bodySmall)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct PlaylistSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.search)
                .font(AppFont.sized(15, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.findAPlaylist, text: $text)
                .font(CollectionsType.body)
                .submitLabel(.search)
                .accessibilityIdentifier("picker.searchField")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.clearSearch)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }
}

private struct PlaylistRow: View {
    let playlist: UserPlaylist
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ArtworkImage(playlist.thumbnailUrl, pixels: ArtworkSize.row, cornerRadius: 7)
                    .artworkFrame(44, cornerRadius: 7)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(CollectionsType.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !playlist.subtitle.isEmpty {
                        Text(playlist.subtitle)
                            .font(CollectionsType.bodySmall)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.sized(22, weight: .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(SheetRowButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("picker.playlist")
    }
}

/// Name and visibility, and nothing else (PlaylistPickerSheet.kt's NewPlaylistForm): YouTube also
/// takes a description, which nobody fills in from a phone at the moment of saving a song.
struct NewPlaylistForm: View {
    /// Nil when the sheet opened straight onto the form: its own close button dismisses it.
    let onBack: (() -> Void)?
    var onClose: (() -> Void)? = nil
    let onCreate: (String, PlaylistPrivacy) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var privacy: PlaylistPrivacy = .private
    @FocusState private var focused: Bool

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTopBar(
                leadingSymbol: onBack != nil ? "chevron.backward" : "xmark",
                leadingLabel: onBack != nil ? L10n.back : L10n.close,
                leadingIdentifier: onBack != nil ? "playlist.back" : "playlist.close",
                onLeading: {
                    focused = false
                    (onBack ?? onClose ?? { dismiss() })()
                },
                confirmLabel: L10n.createPlaylist,
                confirmEnabled: canCreate,
                confirmIdentifier: "playlist.create",
                onConfirm: submit
            ) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.newPlaylist)
                        .font(CollectionsType.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(L10n.savedToYoutubeMusicAccount)
                        .font(CollectionsType.bodySmall)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            SheetDivider(color: Color.primary.opacity(0.12))

            ScrollView {
                VStack(spacing: 0) {
                    PillNameField(placeholder: L10n.playlistName, text: $name, focused: $focused, onSubmit: submit)
                    SheetHeading(text: L10n.whoCanSeeIt.uppercased(with: LanguageBundle.locale))
                    PlaylistPrivacyOptions(selection: privacy) { privacy = $0 }
                }
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        // Opened to be typed into: the keyboard comes up with it.
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.newPlaylist")
    }

    private func submit() {
        guard canCreate else { return }
        focused = false
        onCreate(name, privacy)
    }
}

/// The editor starts from the live playlist header, never a possibly stale Library card.
struct EditPlaylistSheet: View {
    let playlist: UserPlaylist
    let listener: String

    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var original: PlaylistMetadata?
    @State private var draft = PlaylistMetadata(title: "", description: "", privacy: nil)
    @State private var loadFailed = false
    @State private var loadAttempt = 0
    @State private var saving = false
    @State private var saveFailed = false
    @FocusState private var nameFocused: Bool

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }

    private var changes: PlaylistMetadata? {
        guard let original, !saving else { return nil }
        var edited = draft
        if draft.title != original.title {
            edited.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return edited.title.isEmpty || edited == original ? nil : edited
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTopBar(
                leadingSymbol: "xmark", leadingLabel: L10n.cancel, leadingIdentifier: "playlist.cancelEdit",
                onLeading: { dismiss() },
                confirmLabel: L10n.save, confirmEnabled: changes != nil, confirmIdentifier: "playlist.saveEdit",
                onConfirm: save
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("edit_playlist")).font(CollectionsType.title)
                    if !store.service.accountName.isEmpty {
                        Text(store.service.accountName).font(CollectionsType.bodySmall).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            SheetDivider()
            if saving { ProgressView().padding(.top, 8) }
            if saveFailed {
                Label(L10n.tr("playlist_save_failed"), systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
            }
            if original != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        SheetHeading(text: L10n.playlistName)
                        PillNameField(placeholder: L10n.playlistName, text: $draft.title,
                                      focused: $nameFocused, verticalPadding: 8) {
                            nameFocused = false
                        }
                        SheetHeading(text: L10n.tr("playlist_description"))
                        TextField(L10n.tr("playlist_description"), text: $draft.description, axis: .vertical)
                            .font(CollectionsType.body)
                            .lineLimit(3...8)
                            .padding(12)
                            .background { PlaylistControlBackground(shape: RoundedRectangle(cornerRadius: 11)) }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("playlist.description")
                        SheetHeading(text: L10n.whoCanSeeIt)
                        PlaylistPrivacyOptions(selection: draft.privacy) { draft.privacy = $0 }
                        if draft.privacy == nil {
                            Text(L10n.tr("playlist_visibility_unknown"))
                                .font(CollectionsType.bodySmall)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 22)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            } else if loadFailed {
                MessageState(message: L10n.tr("playlist_load_failed"), actionLabel: L10n.retry) {
                    loadAttempt += 1
                }
                Spacer()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .disabled(saving)
        .environment(\.playlistEditorGlass, true)
        .presentationCornerRadius(26)
        .presentationBackground {
            if colorScheme == .dark {
                ArtworkPaletteReader(artwork: playlist.thumbnailUrl) { palette in
                    PlayerSheetGlassBackdrop(tintWash: palette.wash.color)
                }
            } else if reduceTransparency || settings.reduceDynamicBlur {
                Color(.systemBackground)
            } else {
                Rectangle().fill(.thinMaterial)
            }
        }
        .interactiveDismissDisabled(saving)
        .task(id: loadAttempt) {
            loadFailed = false
            let details = await store.playlistMetadata(playlist, listener: listener)
            guard !Task.isCancelled else { return }
            guard let details else {
                loadFailed = true
                return
            }
            draft = details
            original = details
        }
        .onChange(of: store.service.listenerKey) { _, current in
            if current != listener { dismiss() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.editPlaylist")
        .inAppLayoutDirection()
    }

    private func save() {
        guard let original, let changes else { return }
        nameFocused = false
        saving = true
        saveFailed = false
        Task {
            let saved = await store.updatePlaylist(playlist, listener: listener, from: original, to: changes)
            saving = false
            if saved {
                dismiss()
            } else {
                saveFailed = true
            }
        }
    }
}

private struct PlaylistPrivacyOptions: View {
    let selection: PlaylistPrivacy?
    let onSelect: (PlaylistPrivacy) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { options }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 10) { options }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private var options: some View {
        ForEach(PlaylistPrivacy.allCases, id: \.self) { option in
            PrivacyPill(option: option, selected: option == selection) { onSelect(option) }
        }
    }
}

/// A visibility choice with the glyph that says what it means — a padlock, a shared link, a globe.
private struct PrivacyPill: View {
    let option: PlaylistPrivacy
    let selected: Bool
    let action: () -> Void

    private var symbol: String {
        switch option {
        case .private: return "lock.fill"
        case .unlisted: return "link"
        case .public: return "globe"
        }
    }

    var body: some View {
        Button {
            Haptics.shared.play(.select)
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(AppFont.sized(13, weight: .semibold))
                Text(L10n.tr("playlist_privacy_\(option.rawValue.lowercased())")).font(CollectionsType.title)
            }
            .foregroundStyle(selected ? AppTheme.onAccent : Color.secondary)
            .padding(.leading, 11)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .background { PlaylistControlBackground(shape: Capsule(), selected: selected) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("privacy.\(option.rawValue)")
    }
}
