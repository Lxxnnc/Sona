import BitChordCore
import Canvas
import InnerTube
import PhotosUI
import PlaybackQueue
import SwiftUI
import Theming

private extension AppleArtistArt.Colors {
    /// Keep the artist's hues while adapting text and surface brightness to the app theme.
    func palette(dark: Bool) -> ArtworkPalette {
        let base = ThemeColor(argb: background)
        let seed = ArtworkSeed(dominant: base, vibrant: ThemeColor(argb: accent ?? background),
                               edge: base, topBandLuminance: base.luminance)
        return seed.palette(dark: dark)
    }
}

/// An artist page (ports ui/screens/DetailScreen.kt's artist half, placed the way MainActivity.kt
/// places it).
///
/// The artist's portrait or video with their wordmark or name, subscriber and monthly-listener chips,
/// Subscribe (signed in, where the header offers it), the labelled Play pill and Shuffle; "About the
/// artist"; Top songs — up to twenty, paged sideways four to a column; then each release shelf
/// (Albums, Singles & EPs…) capped at five cards with "Show all" opening the whole shelf as a grid.
struct ArtistScreen: View {
    let browseId: String
    let seed: BrowseItem?

    @Environment(AppModel.self) private var model
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @AppStorage("artistCompactPlay") private var compactPlay = true
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    /// How far the page has scrolled up (0 at rest), read from the scroll view itself.
    @State private var scrolledBy: CGFloat = 0
    /// Set once the picture's colour is read, so the page appears already tinted.
    @State private var paletteReady = false
    @State private var opened = false
    @State private var loadedListener: String?
    @State private var bar = DetailBarState()
    @State private var activeShelf: HomeShelf?
    @State private var headerArt: HeaderArt?
    @State private var renderedVideo: String?
    @State private var loadedLogo: (url: URL, image: UIImage)?
    @State private var signature: (request: SignatureRequest, ink: SignatureInk)?
    @State private var custom = ArtistCustomization.shared
    @State private var videoMenu = false
    @State private var logoMenu = false
    @State private var adjusting: ArtistAdjustSheet.Target?
    @State private var logoPinchBase: Double?
    @State private var videoPinchBase: Double?
    @State private var pickingVideo = false
    @State private var pickingLogo = false
    @State private var videoItem: PhotosPickerItem?
    @State private var logoItem: PhotosPickerItem?

    private struct SignatureRequest: Equatable {
        let browseID: String
        let name: String
        let base: URL
    }

    private func signatureRequest(for page: DetailPage) -> SignatureRequest? {
        guard settings.signatureAPIEnabled, !page.songs.isLoading, !page.title.isEmpty,
              let base = ArtistSignatures.baseURL(settings.signatureAPIURL) else { return nil }
        return SignatureRequest(browseID: page.browseId, name: page.title, base: base)
    }

    private func ink(for page: DetailPage) -> SignatureInk? {
        // Wait for the logo decision so a fast signature never jumps from the header into About.
        guard headerArt?.browseId == page.browseId, let signature,
              signature.request == signatureRequest(for: page) else { return nil }
        return signature.ink
    }

    private struct HeaderArt {
        let browseId: String
        let portrait: String?
        let artwork: AppleArtistArt?
    }

    private var artwork: AppleArtistArt? {
        headerArt?.browseId == browseId ? headerArt?.artwork : nil
    }

    private var canvas: CanvasArtwork? { canvasAllowed ? artwork?.canvas : nil }

    private var colors: AppleArtistArt.Colors? {
        if let renderedVideo, renderedVideo == canvas?.url, let videoColors = artwork?.videoColors {
            return videoColors
        }
        return artwork?.portraitColors
    }

    private func playColor(on palette: ArtworkPalette) -> ThemeColor {
        guard let fill = artwork?.keyColor ?? colors?.accent else { return .white }
        let original = ThemeColor(argb: fill)
        // Preserve the editorial color whenever the capsule already stands out against the wash.
        for step in 0...10 {
            let candidate = original.mixed(with: palette.onBackground, fraction: Double(step) / 10)
            if candidate.contrastRatio(over: palette.wash) >= 3 { return candidate }
        }
        return palette.onBackground
    }

    private var canvasAllowed: Bool {
        !settings.disableArtistVideo && !systemReduceMotion && !settings.reduceAnimation &&
            model.network.status.isOnline &&
            CanvasPolicy.isAllowed(animatedCanvas: settings.animatedCanvas,
                                   canvasOverCellular: settings.canvasOverCellular,
                                   network: model.network.status)
    }

    private var store: CollectionsStore { CollectionsStore.shared(for: model) }

    private var page: DetailPage {
        store.page(browseId) ?? DetailPage(
            browseId: browseId, title: seed?.title ?? "", subtitle: seed?.subtitle ?? "",
            thumbnailUrl: seed?.thumbnailUrl, songs: .loading, type: .artist
        )
    }

    var body: some View {
        let page = page
        // Motion preferences gate the video only. A still header has its own logo and colors.
        let requestID = model.network.status.isOnline && !page.songs.isLoading ? page.browseId : nil
        let signatureID = requestID == nil ? nil : signatureRequest(for: page)
        // The portrait's own colours, strong under the photo (not the editorial navy of the catalogue's art).
        ArtworkPaletteReader(artwork: artworkURLString(for: page), artist: true) { palette in
            GeometryReader { proxy in
                content(page: page, palette: palette, size: proxy.size)
                    // The page waits for its own colour (read from the top of the picture) before it
                    // shows, so the first frame already has it and it doesn't change as it loads.
                    .opacity(paletteReady ? 1 : 0)
                    .animation(.easeOut(duration: 0.18), value: paletteReady)
                    .task(id: artworkURLString(for: page)) {
                        // The colour source can change under the page (an artist's video frame
                        // replaces the portrait once it's made), so hide the page until the new
                        // source's colour is read, or the old source's colour shows first.
                        paletteReady = false
                        if let url = artworkURLString(for: page).flatMap(URL.init(string:)) {
                            _ = await ArtworkPaletteCache.shared.topSeed(for: url)
                        }
                        paletteReady = true
                    }
                    .overlay(alignment: .top) {
                        // Keep the status icons readable even as the video changes brightness.
                        if proxy.safeAreaInsets.top > 0 {
                            LinearGradient(stops: [
                                .init(color: .black.opacity(0.16), location: 0),
                                .init(color: .black.opacity(0.06), location: 0.5),
                                .init(color: .clear, location: 1),
                            ], startPoint: .top, endPoint: .bottom)
                            .frame(height: proxy.safeAreaInsets.top + 24)
                            .ignoresSafeArea(edges: .top)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
            }
            // Outside the scroll view, so the header's reading moves as the page scrolls.
            .coordinateSpace(name: "artist")
            .background(ArtworkWash(palette: palette))
            .navigationDestination(item: $activeShelf) { shelf in
                ArtistShelfGridPage(shelf: shelf, palette: palette, onOpen: open, onLongPress: longPress)
                    .navigationTitle(shelf.title)
            }
        }
        .modifier(DetailBar(state: bar, title: page.title))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: requestID) {
            guard let requestID else {
                if headerArt?.browseId != page.browseId { headerArt = nil }
                return
            }
            do {
                let art = await AppleArtistArtRepository.shared.art(for: page)
                try Task.checkCancellation()
                // The video, logo and colours show as soon as Apple has answered; the sharper
                // portrait swaps in once it has decoded, rather than holding everything for it.
                headerArt = HeaderArt(browseId: requestID, portrait: nil, artwork: art)
                if let url = art?.heroURL,
                   await ArtworkImageCache.shared.image(for: url, pixels: ArtworkSize.header) != nil {
                    try Task.checkCancellation()
                    headerArt = HeaderArt(browseId: requestID, portrait: url.absoluteString, artwork: art)
                }
            } catch {
                if !Task.isCancelled { DebugLog.w("ArtistScreen", "Artist artwork unavailable", error: error) }
            }
        }
        .task(id: signatureID) {
            guard let signatureID else {
                if signatureRequest(for: page) == nil { signature = nil }
                return
            }
            guard signature?.request != signatureID else { return }
            do {
                let result = await ArtistSignatures.shared.signature(for: signatureID.name, base: signatureID.base)
                try Task.checkCancellation()
                signature = result.map { (signatureID, $0) }
            } catch {
                if !Task.isCancelled { DebugLog.w("ArtistScreen", "Artist signature unavailable", error: error) }
            }
        }
        .task(id: artwork?.wordmark?.url) {
            guard let url = artwork?.wordmark?.url else {
                loadedLogo = nil
                return
            }
            guard loadedLogo?.url != url else { return }
            do {
                // The CDN can take a moment to produce a new PNG. Leave the name up meanwhile.
                for attempt in 0...2 {
                    if attempt > 0 { try await Task.sleep(for: .milliseconds(800)) }
                    let image = await ArtworkImageCache.shared.image(for: url)
                    try Task.checkCancellation()
                    if let image {
                        loadedLogo = (url, image)
                        return
                    }
                }
                DebugLog.d("ArtistScreen", "Wordmark unavailable, keeping the artist name")
            } catch {
                if !Task.isCancelled { DebugLog.w("ArtistScreen", "Wordmark loading failed", error: error) }
            }
        }
        .task(id: store.service.listenerKey) {
            let listener = store.service.listenerKey
            let needsLoad = !opened
                || loadedListener != listener
                || store.page(browseId) == nil
                || (store.page(browseId)?.songs.isLoading == true && !store.isPageLoading(browseId))
            guard needsLoad else { return }
            opened = true
            loadedListener = listener
            await Task { await store.openPage(browseId, seed: seed, type: .artist) }.value
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.artist")
    }

    @ViewBuilder
    private func content(page: DetailPage, palette: ArtworkPalette, size: CGSize) -> some View {
        let artHeight = detailArtHeight(size: size, isArtist: true)
        let songs = page.songs.value ?? []
        let aboutInk = artwork?.wordmark == nil ? nil : ink(for: page)
        ScrollView {
            // The header outside the lazy stack, so its scroll reading survives it going out of
            // sight (see AlbumPlaylistScreen).
            VStack(spacing: 0) {
            header(page: page, palette: palette, artHeight: artHeight, width: size.width)
            LazyVStack(spacing: 0) {
                if page.monthlyListenerCount != nil {
                    statsRow(page: page, palette: palette)
                }
                if !songs.isEmpty {
                    actionRow(page: page, palette: palette, songs: songs)
                        .padding(.bottom, 16)
                }
                if let latest = latestRelease(in: page) {
                    LatestReleaseCard(item: latest, palette: palette) { open(latest) }
                        .padding(.horizontal, CollectionsMetrics.gutter)
                        .padding(.bottom, 8)
                }
                switch page.songs {
                case .loading:
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<4, id: \.self) { _ in SongRowSkeleton() }
                        ShelfSkeleton()
                    }
                case .error(let message):
                    MessageState(message: message, textColor: palette.onBackgroundVariantColor)
                case .success(let all):
                    topSongs(CollectionsLimits.topSongs(of: all), page: page, palette: palette, width: size.width)
                }
                ForEach(Array(page.sections.enumerated()), id: \.element.feedKey) { _, shelf in
                    releaseShelf(shelf, palette: palette)
                        .padding(.top, 22)
                }
                if let description = page.description, !description.isEmpty {
                    AboutSection(title: L10n.aboutArtist, text: description, palette: palette)
                } else if aboutInk != nil {
                    DetailSectionHeading(title: L10n.aboutArtist, palette: palette)
                }
                if let aboutInk {
                    ArtistAutograph(ink: aboutInk, name: page.title, palette: palette, height: 56, inHeader: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, CollectionsMetrics.aboutGutter)
                        .padding(.vertical, 14)
                }
            }
            }
        }
        .modifier(ScrollOffsetTracker(offset: $scrolledBy))
        .collectionsListBottomInset()
        .ignoresSafeArea(edges: .top)
        // A pull down from the top belongs to this page's stretch, not to the system's Control
        // Centre edge gesture, which would otherwise open over it.
        .defersSystemGestures(on: .top)
        // iOS 26 draws a hard-edged scroll edge line under the top of the page; the header paints its own top.
        .modifier(HiddenTopScrollEdge())
    }

    private func artworkURLString(for page: DetailPage) -> String? {
        custom.videoFrame(for: browseId) ?? portrait(for: page)
    }

    private func portrait(for page: DetailPage) -> String? {
        guard headerArt?.browseId == page.browseId else { return page.thumbnailUrl }
        return headerArt?.portrait ?? page.thumbnailUrl
    }

    private func header(page: DetailPage, palette: ArtworkPalette, artHeight: CGFloat, width: CGFloat) -> some View {
        let video = canvas
        return ZStack(alignment: .bottom) {
            DetailArtworkHeaderBackground(
                artwork: portrait(for: page), palette: palette, artHeight: artHeight,
                reduceBlur: settings.reduceDynamicBlur,
                canvas: custom.videoURL(for: browseId) == nil ? video : nil, canvasPlaying: !bar.scrolled,
                onCanvasRendered: { visible in
                    if visible { renderedVideo = video?.url }
                    else if renderedVideo == video?.url { renderedVideo = nil }
                },
                localVideo: custom.videoURL(for: browseId),
                videoZoom: custom.layout(for: browseId).videoZoom,
                videoX: custom.layout(for: browseId).videoX,
                videoY: custom.layout(for: browseId).videoY
            )
            // The blur spreads the picture's edges into the space around it; that space takes the
            // page's own colour, not the system's, so light mode doesn't tint the blur.
            // It fades out toward the foot, so the picture's lower edge doesn't leave a hard line
            // against the page below.
            .background(palette.backgroundColor.mask(
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .init(x: 0.5, y: 0.6), endPoint: .bottom)))
            // Pulled down past the top, the portrait stretches up to follow instead of leaving a
            // seam of page colour above it (it grows from its foot, so the face just gets bigger).
            // Scrolled up under the page, only the picture blurs; the name and logo stay sharp.
            .visualEffect { [scrolledBy] content, proxy in
                let minY = proxy.frame(in: .named("artist")).minY
                let pull = max(minY, 0)
                let scrolled = scrolledBy
                let progress = min(scrolled / max(artHeight * 0.6, 1), 1)
                return content
                    .scaleEffect(1 + pull / max(artHeight, 1), anchor: .bottom)
                    .blur(radius: progress * 18)
            }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.5) {
                Haptics.shared.play(.select)
                videoMenu = true
            }
            .simultaneousGesture(MagnifyGesture().onChanged { value in
                guard custom.videoURL(for: browseId) != nil else { return }
                let base = videoPinchBase ?? custom.layout(for: browseId).videoZoom
                videoPinchBase = base
                var layout = custom.layout(for: browseId)
                layout.videoZoom = min(max(base * value.magnification, 1), 3)
                custom.setLayout(layout, for: browseId)
            }.onEnded { _ in videoPinchBase = nil })
            Group {
                if let own = custom.logo(for: browseId) {
                    Image(uiImage: own)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 84 * custom.layout(for: browseId).logoScale)
                        .offset(y: custom.layout(for: browseId).logoY * 40)
                        .padding(.bottom, 16)
                        .simultaneousGesture(MagnifyGesture().onChanged { value in
                            let base = logoPinchBase ?? custom.layout(for: browseId).logoScale
                            logoPinchBase = base
                            var layout = custom.layout(for: browseId)
                            layout.logoScale = min(max(base * value.magnification, 0.4), 2.5)
                            custom.setLayout(layout, for: browseId)
                        }.onEnded { _ in logoPinchBase = nil })
                } else if let logo = artwork?.wordmark, let loadedLogo, loadedLogo.url == logo.url {
                    let maxHeight = artHeight * 0.30
                    Image(uiImage: loadedLogo.image)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: min(width * 0.82, maxHeight * logo.aspect))
                        .frame(maxHeight: maxHeight, alignment: .bottom)
                        .shadow(color: .black.opacity(0.45), radius: 5, y: 2)
                        .padding(.bottom, 20)
                } else if artwork?.wordmark == nil, let ink = ink(for: page) {
                    ArtistAutograph(ink: ink, name: page.title, palette: palette, height: artHeight * 0.21, inHeader: true)
                        .frame(maxWidth: width * 0.574)
                        .padding(.bottom, 16)
                } else {
                    Text(page.title)
                        .font(CollectionsType.display)
                        .foregroundStyle(palette.onBackgroundColor)
                        .shadow(color: palette.washColor, radius: 4)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, CollectionsMetrics.headerGutter)
                        .padding(.top, 14)
                        .padding(.bottom, 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(page.title))
            .accessibilityAddTraits(.isHeader)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.5) {
                Haptics.shared.play(.select)
                logoMenu = true
            }
            .accessibilityIdentifier("detail.title")
        }
        .confirmationDialog("Artist video", isPresented: $videoMenu, titleVisibility: .visible) {
            Button("Choose a video") { pickingVideo = true }
            if custom.videoURL(for: browseId) != nil { Button("Resize and move the video") { adjusting = .video } }
            if custom.videoURL(for: browseId) != nil {
                Button("Remove video", role: .destructive) { custom.removeVideo(for: browseId) }
            }
        } message: {
            Text("A short clip that plays muted and loops over the photo. It stays on this device.")
        }
        .confirmationDialog("Artist logo", isPresented: $logoMenu, titleVisibility: .visible) {
            Button("Choose a logo") { pickingLogo = true }
            if custom.logo(for: browseId) != nil { Button("Resize and move the logo") { adjusting = .logo } }
            if custom.logo(for: browseId) != nil {
                Button("Remove logo", role: .destructive) { custom.removeLogo(for: browseId) }
            }
        } message: {
            Text("An image, ideally a transparent PNG, shown instead of the name. It stays on this device.")
        }
        .sheet(item: $adjusting) { target in
            ArtistAdjustSheet(artistID: browseId, target: target)
                .presentationDetents([.height(380), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(380)))
        }
        .task(id: custom.videoURL(for: browseId)) {
            if custom.videoURL(for: browseId) != nil, custom.videoFrame(for: browseId) == nil {
                await custom.makeFrame(for: browseId)
            }
        }
        .photosPicker(isPresented: $pickingVideo, selection: $videoItem, matching: .videos)
        .photosPicker(isPresented: $pickingLogo, selection: $logoItem, matching: .images)
        .onChange(of: videoItem) { _, item in
            guard let item else { return }
            videoItem = nil
            Task {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) {
                    try? await custom.setVideo(from: movie.url, for: browseId)
                    try? FileManager.default.removeItem(at: movie.url)
                }
            }
        }
        .onChange(of: logoItem) { _, item in
            guard let item else { return }
            logoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    custom.setLogo(image, for: browseId)
                }
            }
        }
        // Where the header sits against the page: past the foot of the artwork, its title is under
        // the bar and the bar takes it (MainActivity's `detailScrolled`). Read as geometry rather
        // than through a preference, which a scroll view does not re-send as it scrolls.
        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("artist")).minY }) { minY in
            guard artHeight > 0 else { return }
            let now = -minY > artHeight - 40
            if now != bar.scrolled { withAnimation(.easeInOut(duration: 0.2)) { bar.scrolled = now } }
        }
    }

    private func statsRow(page: DetailPage, palette: ArtworkPalette) -> some View {
        Text(page.monthlyListenerCount.map { L10n.monthlyListeners(DetailText.leadingNumber($0)) } ?? "")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.white.opacity(0.62))
            .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CollectionsMetrics.gutter)
        .padding(.bottom, 14)
    }

    private func actionRow(page: DetailPage, palette: ArtworkPalette, songs: [Song]) -> some View {
        let subscription = store.service.isSignedIn ? page.subscription : nil
        return HStack(spacing: 10) {
            // Subscribing sits where saving does on a release, with the same pair of icons.
            if let subscription {
                CircleIconButton(symbol: subscription.subscribed ? AppSymbol.check : AppSymbol.plus,
                                 label: subscription.subscribed ? L10n.unsubscribe : L10n.subscribe, size: compactPlay ? 42 : 50,
                                 haptic: subscription.subscribed ? .toggleOff : .toggleOn, identifier: "artist.subscribe") {
                    Task { await store.toggleSubscription(browseId) }
                }
            }
            PlayPill(iconOnly: compactPlay, size: compactPlay ? 58 : 50, fill: compactPlay ? .white : playColor(on: palette),
                     isPlaying: playingFromHere && player.playWhenReady,
                     glyph: palette.backgroundColor) {
                if playingFromHere {
                    player.togglePlayPause()
                } else {
                    player.play(songs, startAt: 0, source: source(page))
                }
            }
            CircleIconButton(symbol: AppSymbol.shuffle, label: L10n.shuffle, size: compactPlay ? 42 : 50, haptic: .resume, identifier: "detail.shuffle") {
                player.shufflePlay(songs, source: source(page))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, CollectionsMetrics.headerGutter)
    }

    /// Twenty songs at most, four to a column, paged sideways so the release shelves stay in reach.
    private func topSongs(_ top: [Song], page: DetailPage, palette: ArtworkPalette, width: CGFloat) -> some View {
        let columns = CollectionsLimits.columns(of: top)
        let current = PlayingMatch.index(in: top, current: player.currentSong, preferredIndex: player.currentIndex)
        // Track columns leave the next one peeking in, the cue that the grid pages sideways.
        let columnWidth = max(min(width - CollectionsMetrics.gutter * 2 - 36, 420), 240)
        return VStack(alignment: .leading, spacing: 0) {
            DetailSectionHeading(title: L10n.topSongs, palette: palette)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { columnIndex, column in
                        VStack(spacing: 0) {
                            ForEach(Array(column.enumerated()), id: \.offset) { offset, song in
                                let index = columnIndex * CollectionsLimits.songsPerColumn + offset
                                CompactSongRow(song: song, isCurrent: current == index, palette: palette) {
                                    player.play(top, startAt: index, source: source(page))
                                } onMore: {
                                    model.router.present(.songActions(song))
                                }
                            }
                        }
                        .frame(width: columnWidth)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, CollectionsMetrics.gutter)
            }
            .scrollTargetBehavior(.viewAligned)
            .accessibilityIdentifier("artist.topSongs")
        }
    }

    private func releaseShelf(_ shelf: HomeShelf, palette: ArtworkPalette) -> some View {
        let (items, canShowAll) = CollectionsLimits.releaseRow(shelf.items)
        let playing = PlayingMatch.shelf(items, current: player.currentSong)
        return VStack(alignment: .leading, spacing: 0) {
            DetailSectionHeading(title: shelf.title, palette: palette, onShowAll: canShowAll ? { activeShelf = shelf } : nil)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(IndexedShelfItem.list(items)) { entry in
                        SectionCard(item: entry.item, isCurrent: playing.contains(entry.index), palette: palette)
                            .heldContextTrigger(enabled: entry.item.hasCardMenu, onTap: { open(entry.item) }, onHold: { longPress(entry.item) })
                    }
                }
                .padding(.horizontal, CollectionsMetrics.gutter)
            }
        }
    }

    /// The queue is this artist's, so Play pauses and resumes it instead of starting over.
    private var playingFromHere: Bool { player.queue.playingFrom?.id == browseId }

    private func source(_ page: DetailPage) -> QueueSource {
        QueueSource(title: page.title, type: .browse, id: browseId)
    }

    /// The newest album, single or EP on the page: the most recent year in a card's caption,
    /// the first listed when the years tie.
    private func latestRelease(in page: DetailPage) -> ShelfItem? {
        var best: (year: Int, item: ShelfItem)?
        for shelf in page.sections {
            for item in shelf.items {
                guard let id = item.browseId, BrowseType.of(browseId: id, fallback: .album) == .album,
                      let range = item.subtitle.range(of: #"(19|20)\d{2}"#, options: .regularExpression),
                      let year = Int(item.subtitle[range]) else { continue }
                if best == nil || year > best!.year { best = (year, item) }
            }
        }
        return best?.item
    }

    private func open(_ item: ShelfItem) {
        guard let route = Self.route(for: item) else { return }
        model.router.open(route)
    }

    /// Where a card on an artist page goes (MainActivity's `onSectionItemClick`): opened as an album
    /// unless its id says otherwise — `openDetail` runs the id through `browseTypeOf` first, so a
    /// "Fans might also like" artist or a "Featured on" playlist opens as what it is.
    static func route(for item: ShelfItem) -> AppRoute? {
        guard let id = item.browseId, !id.isEmpty else { return nil }
        let seed = BrowseItem(browseId: id, title: item.title, subtitle: item.subtitle, thumbnailUrl: item.thumbnailUrl,
                              type: BrowseType.of(browseId: id, fallback: .album))
        return AppRoute.browse(id, seed: seed)
    }

    /// Holding a card: the release's menu, the same one every shelf opens; an artist card gets none.
    private func longPress(_ item: ShelfItem) {
        guard let browse = item.asBrowseItem(), browse.type != .artist else { return }
        Haptics.shared.play(.select)
        model.router.present(.browseActions(browse))
    }
}

private struct ArtistAutograph: View {
    let ink: SignatureInk
    let name: String
    let palette: ArtworkPalette
    let height: CGFloat
    let inHeader: Bool

    var body: some View {
        let caption = String(format: L10n.tr("signed_by"), locale: LanguageBundle.locale, name)
        let width = height * CGFloat(ink.image.width) / CGFloat(ink.image.height)
        VStack(alignment: inHeader ? .center : .leading, spacing: 6) {
            Image(decorative: ink.image, scale: 1)
                .renderingMode(ink.isTemplate ? .template : .original)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: width, maxHeight: height, alignment: inHeader ? .center : .leading)
                .foregroundStyle(palette.onBackgroundColor)
                .shadow(color: palette.washColor, radius: inHeader ? 4 : 0)
            Text(caption)
                .font(.footnote.weight(.medium))
                .multilineTextAlignment(inHeader ? .center : .leading)
                .foregroundStyle(palette.onBackgroundColor)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "1.2M subscribers" / "3.4M monthly listeners" (DetailScreen.kt's StatChip).
private struct StatChip: View {
    let symbol: String
    let text: String
    let palette: ArtworkPalette

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(text).font(CollectionsType.label).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(palette.onBackgroundVariantColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// A release shelf's "Show all" (DetailScreen.kt's ArtistShelfGridPage): the whole shelf as a grid,
/// on the page's own background.
struct ArtistShelfGridPage: View {
    @Environment(PlayerController.self) private var player
    let shelf: HomeShelf
    let palette: ArtworkPalette
    let onOpen: (ShelfItem) -> Void
    let onLongPress: (ShelfItem) -> Void

    @State private var gridWidth: CGFloat = UIScreen.main.bounds.width

    var body: some View {
        let playing = PlayingMatch.shelf(shelf.items, current: player.currentSong)
        let available = gridWidth - CollectionsMetrics.gutter * 2
        let count = CollectionsMetrics.gridColumns(available: available)
        let columns = Array(repeating: GridItem(.flexible(), spacing: CollectionsMetrics.gridSpacing, alignment: .top), count: count)
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(IndexedShelfItem.list(shelf.items)) { entry in
                    SectionCard(item: entry.item, isCurrent: playing.contains(entry.index), palette: palette, width: nil)
                        .onTapGesture { onOpen(entry.item) }
                        .onLongPressGesture(minimumDuration: 0.4) { onLongPress(entry.item) }
                }
            }
            .padding(.horizontal, CollectionsMetrics.gutter)
            .padding(.vertical, 16)
        }
        .collectionsListBottomInset()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 0 { gridWidth = width }
        }
        .background(palette.backgroundColor.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.artistShelf")
    }
}

/// "Latest Release": the newest record as one soft card under the Play row.
private struct LatestReleaseCard: View {
    let item: ShelfItem
    let palette: ArtworkPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ArtworkImage(item.thumbnailUrl, pixels: ArtworkSize.card, cornerRadius: 12)
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Latest Release")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(palette.onBackgroundVariantColor)
                    Text(item.title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(palette.onBackgroundColor)
                        .lineLimit(2)
                    Text(item.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.onBackgroundVariantColor)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(palette.elevatedColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("artist.latestRelease")
    }
}

/// Hides the system's top scroll edge effect (the line that appears as the page scrolls under the
/// status bar) on iOS 26; earlier systems draw none.
private struct HiddenTopScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}

/// Reads the scroll view's own offset, so the blur starts from a true rest of 0 rather than from
/// wherever the header was first measured (which left the picture blurred at the top).
private struct ScrollOffsetTracker: ViewModifier {
    @Binding var offset: CGFloat

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, new in
                offset = max(new, 0)
            }
        } else {
            content
        }
    }
}
