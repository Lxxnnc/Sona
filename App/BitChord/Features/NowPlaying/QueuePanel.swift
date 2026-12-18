import BitChordCore
import PlaybackQueue
import SwiftUI

/// The live queue, in the player itself (ports ui/player/PlayerQueue.kt's InlineQueue).
///
/// What's playing, then each section in running order — what the listener queued ("Next in
/// queue", with Clear), the album or playlist ("Next from …"), and AutoPlay's suggestions under
/// their own heading. Tap a row to jump to it, drag it by its handle to reorder it within its own
/// section — a drag never leaves its section, and the playing row doesn't move — tap its ✕ to
/// remove it. (Android drew the lifted row itself over a LazyColumn; a List's own reordering is
/// the native equivalent, and it is started from the same handle.) While a Listen Together host holds the controls the queue
/// is there to be looked at, not worked.
///
/// Drawn in white over the player's backdrop, and scrolls back to the top on a track change.
struct QueuePanel: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @State private var hasScrolledOnce = false
    @State private var selecting = false
    @State private var selectedEntryIDs: Set<String> = []

    var body: some View {
        let sections = player.sections
        let showHistory = player.settings.showQueueHistory
        let locked = player.controlsLocked
        let allRows = selectableRows(in: sections)
        let selectedRows = allRows.filter { selectedEntryIDs.contains($0.id) }
        VStack(alignment: .leading, spacing: 4) {
            header(sections: sections, allRows: allRows, selectedCount: selectedRows.count, locked: locked)
            ScrollViewReader { proxy in
                List {
                    // Each heading is the first row of its section, never a Section header: a
                    // plain List pins its headers to the top while their rows scroll on under
                    // them, and Android's headings are ordinary LazyColumn items that scroll
                    // away with the list.
                    Color.clear
                        .frame(height: 0)
                        .queueHeadingRow()
                        .id(QueueListAnchor.top)
                    if !sections.history.isEmpty {
                        Section {
                            QueueHeading(title: L10n.previouslyPlayed)
                                .padding(.top, 12)
                                .padding(.bottom, 6)
                                .queueHeadingRow()
                            ForEach(sections.history) { row in
                                queueRowView(row, isCurrent: false, draggable: false, locked: locked)
                            }
                        }
                    }
                    if !sections.user.isEmpty {
                        Section {
                            QueueHeading(title: L10n.nextInQueue) {
                                ClearQueueButton(locked: locked, font: .subheadline.weight(.semibold)) { clear() }
                            }
                            .padding(.top, 16)
                            .padding(.bottom, 6)
                            .queueHeadingRow()
                            rows(sections.user, section: .user, locked: locked)
                        }
                    }
                    if !sections.context.isEmpty {
                        Section {
                            QueueHeading(title: sections.contextTitle.map(L10n.nextFrom) ?? L10n.queue)
                                .padding(.top, 16)
                                .padding(.bottom, 6)
                                .queueHeadingRow()
                            rows(sections.context, section: .context, locked: locked)
                        }
                    }
                    if sections.showsAutoplaySection(autoplayEnabled: player.isAutoplayEnabled) {
                        Section {
                            AutoplayHeading(hasTracks: !sections.autoplay.isEmpty)
                                .queueHeadingRow()
                            rows(sections.autoplay, section: .autoplay, locked: locked)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                // Rows size themselves (a track row is 56pt tall, a heading shorter), as
                // LazyColumn items do.
                .environment(\.defaultMinListRowHeight, 0)
                .listSectionSpacing(0)
                .mask(FadingEdges())
                .onAppear {
                    if !hasScrolledOnce {
                        proxy.scrollTo(QueueListAnchor.top, anchor: .top)
                        hasScrolledOnce = true
                    }
                }
                .onChange(of: player.currentIndex) { _, _ in
                    if hasScrolledOnce {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(QueueListAnchor.top, anchor: .top) }
                    } else {
                        proxy.scrollTo(QueueListAnchor.top, anchor: .top)
                        hasScrolledOnce = true
                    }
                }
                .onChange(of: showHistory) { _, _ in
                    if hasScrolledOnce {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(QueueListAnchor.top, anchor: .top) }
                    } else {
                        proxy.scrollTo(QueueListAnchor.top, anchor: .top)
                        hasScrolledOnce = true
                    }
                }
            }
            if selecting {
                QueueSelectionBar(
                    selectedCount: selectedRows.count,
                    onAddToPlaylist: { addSelectedToPlaylist(selectedRows) },
                    onRemove: { removeSelected(selectedRows) }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let undo = player.queueUndo {
                QueueUndoBar(
                    undo: undo,
                    onUndo: {
                        Haptics.shared.play(.select)
                        withAnimation(.easeOut(duration: 0.2)) { _ = player.undoQueueEdit() }
                    },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { player.dismissQueueUndo() }
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: selecting)
        .animation(.easeOut(duration: 0.2), value: player.queueUndo?.id)
        .onChange(of: locked) { _, isLocked in
            if isLocked {
                selecting = false
                selectedEntryIDs.removeAll()
            }
        }
        .onChange(of: allRows.map(\.id)) { _, validIDs in
            let validSet = Set(validIDs)
            selectedEntryIDs.formIntersection(validSet)
            if validIDs.isEmpty { selecting = false }
        }
        .accessibilityIdentifier("nowPlaying.queuePanel")
    }

    @ViewBuilder
    private func header(sections: QueueSections, allRows: [QueueRow], selectedCount: Int, locked: Bool) -> some View {
        HStack(spacing: 8) {
            if selecting {
                Text(selectedCount > 0 ? "\(selectedCount) selected" : "Select songs")
                    .font(AppFont.text(.title3, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                let allSelected = !allRows.isEmpty && selectedEntryIDs.count == allRows.count
                QueueHeaderButton(title: allSelected ? "Deselect" : L10n.selectAll, locked: locked) {
                    Haptics.shared.play(.select)
                    if allSelected {
                        selectedEntryIDs.removeAll()
                    } else {
                        selectedEntryIDs = Set(allRows.map(\.id))
                    }
                }
                .accessibilityIdentifier("queue.selectAll")
                QueueHeaderButton(title: L10n.done, locked: false, weight: .bold) {
                    Haptics.shared.play(.tap)
                    selecting = false
                    selectedEntryIDs.removeAll()
                }
                .accessibilityIdentifier("queue.selectDone")
            } else {
                Text(L10n.queue)
                    .font(AppFont.text(.title2, weight: .bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !locked, !allRows.isEmpty {
                    QueueHeaderButton(title: "Select", locked: locked) {
                        Haptics.shared.play(.tap)
                        selectedEntryIDs.removeAll()
                        selecting = true
                    }
                    .accessibilityIdentifier("queue.select")
                }
            }
        }
    }

    @ViewBuilder
    private func rows(_ rows: [QueueRow], section: QueueSection, locked: Bool) -> some View {
        let userDestID = player.settings.swipeToPlayNext ? player.sections.user.first?.id : player.sections.user.last?.id
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            let canPromote = section != .user || row.id != userDestID
            queueRowView(row, isCurrent: false, draggable: !locked, locked: locked, canPromote: canPromote)
                .prefetchingCovers(after: index, in: rows) { [$0.song.thumbnailUrl] }
        }
        .onMove { offsets, destination in
            move(in: rows, offsets: offsets, destination: destination)
        }
    }

    @ViewBuilder
    private func queueRowView(_ row: QueueRow, isCurrent: Bool, draggable: Bool, locked: Bool, canPromote: Bool = true) -> some View {
        let canSwipe = !locked && !selecting
        QueueSwipeRow(
            enabled: canSwipe,
            canPromote: canPromote,
            playNext: player.settings.swipeToPlayNext,
            onQueue: { promote(row) },
            onRemove: { remove(row) }
        ) {
            QueueRowView(
                row: row,
                isCurrent: isCurrent,
                locked: locked,
                draggable: draggable,
                selecting: selecting,
                selected: selectedEntryIDs.contains(row.id),
                playNextSwipeLabel: player.settings.swipeToPlayNext ? L10n.playNext : L10n.addToQueue,
                onJump: { jump(row) },
                onToggleSelect: { toggleSelection(row) },
                onRemove: { remove(row) },
                onQueueSwipe: { promote(row) }
            )
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
        .moveDisabled(selecting || !draggable)
    }

    // MARK: Actions

    private func selectableRows(in sections: QueueSections) -> [QueueRow] {
        sections.history + sections.user + sections.context + sections.autoplay
    }

    private func toggleSelection(_ row: QueueRow) {
        Haptics.shared.play(.select)
        if !selectedEntryIDs.insert(row.id).inserted {
            selectedEntryIDs.remove(row.id)
        }
    }

    private func addSelectedToPlaylist(_ selectedRows: [QueueRow]) {
        let songs = selectedRows.map(\.song)
        guard !songs.isEmpty else { return }
        Haptics.shared.play(.tap)
        selecting = false
        selectedEntryIDs.removeAll()
        router.present(.playlistPicker(songs))
    }

    private func removeSelected(_ selectedRows: [QueueRow]) {
        let indices = IndexSet(selectedRows.map(\.timelineIndex))
        guard !indices.isEmpty else { return }
        Haptics.shared.play(.tap)
        selecting = false
        selectedEntryIDs.removeAll()
        withAnimation(.easeOut(duration: 0.2)) { _ = player.remove(at: indices) }
    }

    private func jump(_ row: QueueRow) {
        Haptics.shared.play(.tap)
        player.jump(to: row.timelineIndex)
    }

    private func promote(_ row: QueueRow) {
        Haptics.shared.play(.select)
        withAnimation(.easeOut(duration: 0.2)) {
            _ = player.promoteFromSwipe(at: row.timelineIndex)
        }
    }

    private func remove(_ row: QueueRow) {
        Haptics.shared.play(.tap)
        withAnimation(.easeOut(duration: 0.2)) { _ = player.remove(at: row.timelineIndex) }
    }

    private func clear() {
        Haptics.shared.play(.toggleOff)
        withAnimation(.easeOut(duration: 0.2)) { _ = player.clearQueue() }
    }

    private func move(in rows: [QueueRow], offsets: IndexSet, destination: Int) {
        guard let (from, to) = QueuePanelMove.timelineMove(rows: rows.map(\.timelineIndex), offsets: offsets, destination: destination) else { return }
        Haptics.shared.play(.select)
        player.move(from: from, to: to)
    }
}

private enum QueueListAnchor: Hashable {
    case top
}

/// SwiftUI's `onMove` in a section's terms, as the one queue move PlaybackQueue takes.
enum QueuePanelMove {
    /// The timeline move for dragging the row at `offsets` (one row) of a section whose rows sit at
    /// `rows` in the timeline to `destination` ("insert before this position" in the section, as
    /// `onMove` reports it). Nil for a no-op.
    static func timelineMove(rows: [Int], offsets: IndexSet, destination: Int) -> (from: Int, to: Int)? {
        guard offsets.count == 1, let source = offsets.first, rows.indices.contains(source) else { return nil }
        // "Insert before `destination`" counts the moving row itself when it lies above.
        let target = destination > source ? destination - 1 : destination
        let clamped = min(max(target, 0), rows.count - 1)
        guard clamped != source else { return nil }
        return (rows[source], rows[clamped])
    }
}

// MARK: - Rows

private struct QueueRowView: View {
    let row: QueueRow
    let isCurrent: Bool
    let locked: Bool
    var draggable: Bool = true
    var selecting: Bool = false
    var selected: Bool = false
    let playNextSwipeLabel: String
    let onJump: () -> Void
    let onToggleSelect: () -> Void
    let onRemove: () -> Void
    let onQueueSwipe: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.text(.title3))
                    .foregroundStyle(selected ? .white : .white.opacity(0.4))
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            // Clipped to its 44pt square flush-left (aligned with section headers, matching Android).
            ArtworkImage(song: row.song, pixels: ArtworkSize.row, cornerRadius: 6)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                ExplicitSongTitle(song: row.song, font: .body.weight(.semibold), color: .white.opacity(isCurrent ? 1 : 0.92))
                Text(row.song.artist)
                    .font(AppFont.text(.subheadline))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: "waveform")
                    .font(AppFont.text(.subheadline))
                    .foregroundStyle(.white)
                    .accessibilityLabel(L10n.nowPlaying)
            } else if !selecting && !locked && draggable {
                Image(systemName: "line.3.horizontal")
                    .font(AppFont.text(.subheadline, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.38))
                    .frame(width: 24, height: 32)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        // Disabled rather than ignored while the host holds the queue.
        .onTapGesture {
            if selecting {
                onToggleSelect()
            } else if !locked {
                onJump()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selecting && selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: Text(playNextSwipeLabel)) { if !locked && !selecting { onQueueSwipe() } }
        .accessibilityAction(named: Text(L10n.removeFromQueue)) { if !locked && !selecting { onRemove() } }
        .accessibilityHint(selecting ? "" : (isCurrent || locked ? "" : L10n.dragToReorder))
        .accessibilityIdentifier(isCurrent ? "queue.nowPlaying" : "queue.row")
    }
}

private struct QueueHeading<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title)
                .font(AppFont.text(.headline))
                .foregroundStyle(.white.opacity(0.75))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension QueueHeading where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct AutoplayHeading: View {
    let hasTracks: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            // Scaled into its box, as Android's 18dp vector is (the path is 17.8 of its 24-unit
            // viewport): a symbol set by font alone drew wider than the box, and the row, which has
            // no leading inset, cut it off.
            Image(systemName: AppSymbol.infinity)
                .resizable()
                .fontWeight(.semibold)
                .scaledToFit()
                .frame(width: 13.5)
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.autoplay)
                    .font(AppFont.text(.headline))
                    .foregroundStyle(.white)
                Text(hasTracks ? L10n.autoplayQueueDescription : L10n.autoplayEmptyDescription)
                    .font(AppFont.text(.subheadline))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct QueueHeaderButton: View {
    let title: String
    let locked: Bool
    var weight: Font.Weight = .semibold
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(weight))
                .foregroundStyle(.white.opacity(locked ? 0.25 : 0.85))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .modifier(QueueGlassCapsule(opacity: 0.10))
        }
        .buttonStyle(.plain)
        .disabled(locked)
    }
}

private struct QueueSelectionBar: View {
    let selectedCount: Int
    let onAddToPlaylist: () -> Void
    let onRemove: () -> Void

    private var hasSelection: Bool { selectedCount > 0 }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onAddToPlaylist) {
                Label(L10n.addToPlaylist, systemImage: AppSymbol.playlistAdd)
                    .font(AppFont.text(.subheadline, weight: .semibold))
                    .foregroundStyle(.white.opacity(hasSelection ? 1 : 0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(.white.opacity(hasSelection ? 0.16 : 0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection)
            .accessibilityIdentifier("queue.selectionAddToPlaylist")

            Button(action: onRemove) {
                Label(L10n.remove, systemImage: "trash")
                    .font(AppFont.text(.subheadline, weight: .semibold))
                    .foregroundStyle(hasSelection ? Color.red.opacity(0.95) : .white.opacity(0.35))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(.white.opacity(hasSelection ? 0.16 : 0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection)
            .accessibilityIdentifier("queue.selectionRemove")
        }
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

private struct QueueUndoBar: View {
    let undo: QueueUndoState
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(AppFont.text(.subheadline, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityHidden(true)
            Text(undo.message)
                .font(AppFont.text(.subheadline, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo", action: onUndo)
                .font(AppFont.text(.subheadline, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(.white.opacity(0.2), in: Capsule())
                .buttonStyle(.plain)
                .accessibilityIdentifier("queue.undo")
            Button(action: onDismiss) {
                Image(systemName: AppSymbol.close)
                    .font(AppFont.text(.caption, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.close)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(QueueGlassCapsule(opacity: 0.14))
        .padding(.top, 6)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("queue.undoBar")
    }
}

private struct QueueGlassCapsule: ViewModifier {
    var opacity: Double = 0.12

    func body(content: Content) -> some View {
        let shape = Capsule(style: .continuous)
        content
            .background {
                if #available(iOS 26.0, *) {
                    shape.fill(Color.white.opacity(opacity * 0.5))
                        .glassEffect(.clear.tint(Color.black.opacity(0.24)).interactive(), in: shape)
                } else {
                    shape.fill(Color.white.opacity(opacity))
                }
            }
            .overlay {
                shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            }
            .clipShape(shape)
    }
}

private struct ClearQueueButton: View {
    let locked: Bool
    var font: Font = .headline
    let action: () -> Void

    var body: some View {
        Button(L10n.clear, action: action)
            .font(font)
            .foregroundStyle(.white.opacity(locked ? 0.25 : 0.75))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Capsule())
            .buttonStyle(.plain)
            .disabled(locked)
            .accessibilityIdentifier("queue.clear")
    }
}

/// Ports Android `QueueSwipeRow.kt`: progressive rounded-card reveal behind the sliding row
/// (frosted white for Queue/Play Next, muted coral crimson for Remove).
private struct QueueSwipeRow<Content: View>: View {
    let enabled: Bool
    let canPromote: Bool
    let playNext: Bool
    let onQueue: () -> Void
    let onRemove: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var offset: CGFloat = 0
    @State private var rowWidth: CGFloat = 0
    @State private var armed = false
    @State private var engagedHorizontal = false
    @GestureState private var dragging = false

    private var removeColor: Color { Color(red: 0xE3 / 255, green: 0x5B / 255, blue: 0x67 / 255) }

    private func isRemoveGesture(for displacement: CGFloat) -> Bool {
        (layoutDirection == .leftToRight) ? (displacement < 0) : (displacement > 0)
    }

    var body: some View {
        let isRemoving = isRemoveGesture(for: offset)
        let isLeadingSwipe = offset > 0
        let tint: Color = isRemoving ? removeColor : .white
        let revealedWidth = min(abs(offset), max(rowWidth, 1))
        let symbol = isRemoving ? "trash.fill" : (playNext ? AppSymbol.playNext : AppSymbol.addToQueue)

        ZStack {
            if offset != 0 {
                HStack(spacing: 0) {
                    if !isLeadingSwipe { Spacer(minLength: 0) }
                    ZStack(alignment: isLeadingSwipe ? .leading : .trailing) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tint.opacity(0.22))
                        Image(systemName: symbol)
                            .font(AppFont.sized(19, weight: .semibold))
                            .foregroundStyle(tint)
                            .scaleEffect(armed ? 1.12 : 1.0)
                            .padding(isLeadingSwipe ? .leading : .trailing, 18)
                            .opacity(revealedWidth > 18 ? 1 : 0)
                    }
                    .frame(width: revealedWidth)
                    .clipped()
                    if isLeadingSwipe { Spacer(minLength: 0) }
                }
            }

            content
                .offset(x: offset)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { rowWidth = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 16, coordinateSpace: .local)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in
                    guard enabled else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if !engagedHorizontal {
                        guard abs(dx) > abs(dy) * 1.35, abs(dx) > 10 else { return }
                        engagedHorizontal = true
                    }
                    let removing = isRemoveGesture(for: dx)
                    let maxPull = max(rowWidth * 0.72, 160)
                    let clamped = !removing && !canPromote
                        ? (dx >= 0 ? min(dx * 0.25, 24) : max(dx * 0.25, -24))
                        : min(max(dx, -maxPull), maxPull)
                    offset = clamped
                    let threshold = max(rowWidth * 0.45, 110)
                    let eligible = removing || canPromote
                    let nowArmed = eligible && abs(clamped) >= threshold
                    if nowArmed != armed {
                        armed = nowArmed
                        if nowArmed { Haptics.shared.play(.tick) }
                    }
                }
                .onEnded { value in
                    defer { engagedHorizontal = false }
                    guard enabled else { return }
                    let threshold = max(rowWidth * 0.45, 110)
                    let isRemove = isRemoveGesture(for: offset)
                    let canCommit = abs(offset) >= threshold && (isRemove || canPromote)
                    armed = false
                    if canCommit {
                        withAnimation(.spring(duration: 0.24)) { offset = 0 }
                        if isRemove { onRemove() } else { onQueue() }
                    } else {
                        withAnimation(.spring(duration: 0.28)) { offset = 0 }
                    }
                }
        )
        .onChange(of: dragging) { _, now in
            guard !now else { return }
            engagedHorizontal = false
            armed = false
            if offset != 0 {
                withAnimation(.spring(duration: 0.28)) { offset = 0 }
            }
        }
    }
}

private extension View {
    /// A section heading as an ordinary list row: full width, no background, no separator,
    /// and not a place a dragged row can be dropped on.
    func queueHeadingRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .moveDisabled(true)
    }
}

/// Softens the list where it meets the header and the controls (Android's fadingEdges, 28dp).
private struct FadingEdges: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
        }
    }
}
