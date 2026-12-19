import BitChordCore
import Canvas
import Foundation
import SwiftUI

/// Animated covers saved with downloaded songs, so they play with no connection and are not
/// pushed out of the small clip cache. Only progressive clips are kept (Apple's HLS is a stream).
/// Off unless "Download animated covers with songs" is on.
enum DownloadedCanvas {
    static let enabledKey = "downloadAnimatedCovers"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    private static let directory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "DownloadedCanvas", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    private static func name(for song: Song) -> String? {
        YouTubeVideoIdShape.isValid(song.videoId) ? song.videoId : nil
    }

    private static func isStream(_ url: URL) -> Bool { url.absoluteString.contains(".m3u8") }

    /// Looks up and saves the cover for a song that just finished downloading.
    static func save(for song: Song, using repository: CanvasRepository, spotifyFirst: Bool) async {
        guard isEnabled, let name = name(for: song) else { return }
        guard let artwork = await repository.canvasFor(song, spotifyFirst: spotifyFirst),
              let url = artwork.playbackURLs.first, !isStream(url) else { return }
        let clipFile = directory.appending(path: "\(name).mp4")
        if !FileManager.default.fileExists(atPath: clipFile.path) {
            guard let (data, response) = try? await BitChordHTTP.session.data(from: url),
                  ((response as? HTTPURLResponse)?.statusCode ?? 0) / 100 == 2,
                  !data.isEmpty else { return }
            try? data.write(to: clipFile, options: .atomic)
        }
        if let json = try? JSONEncoder().encode(artwork) {
            try? json.write(to: directory.appending(path: "\(name).json"), options: .atomic)
        }
    }

    /// The saved cover for a downloaded song, with its clip put back into the player's cache so it
    /// plays from disk. Nil when none was saved.
    static func artwork(for song: Song) -> CanvasArtwork? {
        guard let name = name(for: song),
              let json = try? Data(contentsOf: directory.appending(path: "\(name).json")),
              let artwork = try? JSONDecoder().decode(CanvasArtwork.self, from: json),
              let url = artwork.playbackURLs.first else { return nil }
        let clipFile = directory.appending(path: "\(name).mp4")
        if !PlayerCanvasClips.cache.contains(url) {
            guard let data = try? Data(contentsOf: clipFile) else { return nil }
            PlayerCanvasClips.cache.store(data, for: url)
        }
        return artwork
    }

    static func remove(videoIds: [String]) {
        for id in videoIds where YouTubeVideoIdShape.isValid(id) {
            try? FileManager.default.removeItem(at: directory.appending(path: "\(id).mp4"))
            try? FileManager.default.removeItem(at: directory.appending(path: "\(id).json"))
        }
    }
}

/// The settings switch for ``DownloadedCanvas``.
struct DownloadCoversToggle: View {
    @AppStorage(DownloadedCanvas.enabledKey) private var on = false
    var body: some View {
        SettingsToggleRow(symbol: "play.square.stack", title: "Download animated covers with songs",
                          subtitle: "Saves each song's animated cover when it finishes downloading, so it plays offline.",
                          isOn: $on)
    }
}

/// Whether the animated cover keeps playing behind the lyrics. Off by default: the lyrics page opens
/// lighter without it, and a fast phone can turn it on.
enum LyricsCoverBackdrop {
    static let key = "lyricsAnimatedCover"
}

struct LyricsCoverBackdropToggle: View {
    @AppStorage(LyricsCoverBackdrop.key) private var on = false
    var body: some View {
        SettingsToggleRow(symbol: "play.rectangle", title: "Animated cover behind lyrics",
                          subtitle: "Keeps the animated cover playing under the lyrics and in the small header cover. Off opens the lyrics page lighter and smoother; faster phones can turn it on.",
                          isOn: $on)
    }
}
