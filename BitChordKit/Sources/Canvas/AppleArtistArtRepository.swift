// Resolves verified Apple Music portraits, videos, wordmarks and colors for artist headers.

import BitChordCore
import Foundation
import os

public struct AppleArtistArt: Sendable, Codable {
    public struct Wordmark: Sendable, Codable {
        public let url: URL
        public let aspect: Double
    }

    /// Packed ARGB values. The portrait and the looping clip can be different photographs.
    public struct Colors: Sendable, Codable {
        public let background: UInt32
        public let accent: UInt32?
    }

    public let heroURL: URL?
    public let canvas: CanvasArtwork?
    public let wordmark: Wordmark?
    public let portraitColors: Colors?
    public let videoColors: Colors?
    public let keyColor: UInt32?
}

public actor AppleArtistArtRepository {
    public static let shared = AppleArtistArtRepository()

    private final class Entry {
        let art: AppleArtistArt?
        init(_ art: AppleArtistArt?) { self.art = art }
    }

    private let cache = NSCache<NSString, Entry>()
    private let log = Logger(subsystem: "com.music.bitchord", category: "AppleArtistArt")

    private init() {
        cache.countLimit = 64
    }

    // What Apple answered for an artist is kept on disk for a week, so an artist seen before opens
    // with its video, logo and colours at once instead of waiting on two more round trips.
    private struct Stored: Codable {
        var savedAt: Date
        var art: AppleArtistArt
    }

    private static let lifetime: TimeInterval = 7 * 24 * 3600
    private var stored: [String: Stored]?

    private static var storeURL: URL {
        (FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("apple-artist-art.json")
    }

    private func storedArt(for key: String) -> AppleArtistArt? {
        if stored == nil {
            stored = (try? Data(contentsOf: Self.storeURL))
                .flatMap { try? JSONDecoder().decode([String: Stored].self, from: $0) } ?? [:]
        }
        guard let entry = stored?[key], Date().timeIntervalSince(entry.savedAt) < Self.lifetime else { return nil }
        return entry.art
    }

    private func remember(_ art: AppleArtistArt, for key: String) {
        if stored == nil { _ = storedArt(for: key) }
        stored?[key] = Stored(savedAt: Date(), art: art)
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: Self.storeURL, options: .atomic) }
    }

    /// Two channels with the same name can have different catalogues. Cache only by channel.
    public func art(for page: DetailPage) async -> AppleArtistArt? {
        guard page.type == .artist, !page.browseId.isEmpty else { return nil }
        let key = page.browseId as NSString
        if let entry = cache.object(forKey: key) { return entry.art }
        if let saved = storedArt(for: page.browseId) {
            cache.setObject(Entry(saved), forKey: key)
            return saved
        }

        let name = AppleArtistCatalogue.matchKey(page.title)
        let titles = AppleArtistCatalogue.titles(songs: page.songs.value ?? [], sections: page.sections)
        let keys = AppleArtistCatalogue.keys(from: titles)
        guard !name.isEmpty, !keys.isEmpty else { return nil }

        do {
            let art = try await AppleArtistPhotos.shared.lookup(
                artistName: page.title, matchKey: name, titleKeys: keys
            ) { try Self.parse($0) }
            try Task.checkCancellation()
            cache.setObject(Entry(art), forKey: key)
            if let art { remember(art, for: page.browseId) }
            return art
        } catch {
            // Keep transient network failures and unrecognised responses eligible for a retry.
            if !Task.isCancelled {
                log.debug("Artist header lookup failed: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }

    private typealias Object = [String: Any]

    private static func parse(_ html: String) throws -> AppleArtistArt? {
        guard let marker = html.range(of: #"id="serialized-server-data""#),
              let start = html[marker.upperBound...].firstIndex(of: ">"),
              let end = html[start...].range(of: "</script>")?.lowerBound else {
            throw URLError(.cannotParseResponse)
        }
        let data = Data(html[html.index(after: start)..<end].utf8)
        guard let header = findHeader(in: try JSONSerialization.jsonObject(with: data)) else {
            throw URLError(.cannotParseResponse)
        }

        let still = header["artwork"] as? Object ?? header["colorBackdropArtwork"] as? Object
        let portrait = still?["dictionary"] as? Object
        let hero = image(portrait, width: 1200, format: "jpg")
        let logo = header["artistLogo"] as? Object
        let wordmark = image(logo?["dictionary"] as? Object, width: 1000, format: "png")
            .map { AppleArtistArt.Wordmark(url: $0.url, aspect: $0.aspect) }
        let video = header["videoArtwork"] as? Object
        let clips = video?["dictionary"] as? Object
        let square = clips?["motionArtistSquare1x1"] as? Object
        let canvas = (square?["video"] as? String).flatMap { value -> CanvasArtwork? in
            guard let url = URL(string: value), url.scheme == "https",
                  url.host?.hasSuffix(".apple.com") == true || url.host?.hasSuffix(".mzstatic.com") == true,
                  url.pathExtension.lowercased() == "m3u8" else { return nil }
            return CanvasArtwork(url: value)
        }
        guard hero != nil || canvas != nil || wordmark != nil else { return nil }
        return AppleArtistArt(
            heroURL: hero?.url, canvas: canvas, wordmark: wordmark,
            portraitColors: colors(portrait),
            videoColors: colors(square?["previewFrame"] as? Object),
            keyColor: color(header["keyColor"])
        )
    }

    private static func color(_ value: Any?) -> UInt32? {
        guard let hex = value as? String, hex.utf8.count == 6,
              hex.allSatisfy(\.isHexDigit), let rgb = UInt32(hex, radix: 16) else { return nil }
        return 0xFF00_0000 | rgb
    }

    private static func colors(_ art: Object?) -> AppleArtistArt.Colors? {
        guard let background = color(art?["bgColor"]) else { return nil }
        return AppleArtistArt.Colors(background: background, accent: color(art?["textColor1"]))
    }

    /// The enclosing sections vary by storefront. Only the artist header carries artistLogo,
    /// including when its value is null. Ignore videos attached to releases further down the page.
    private static func findHeader(in node: Any) -> Object? {
        if let object = node as? Object {
            if object["artistLogo"] != nil { return object }
            for value in object.values {
                if let header = findHeader(in: value) { return header }
            }
        } else if let array = node as? [Any] {
            for value in array {
                if let header = findHeader(in: value) { return header }
            }
        }
        return nil
    }

    private static func image(
        _ art: Object?, width targetWidth: Int, format: String
    ) -> (url: URL, aspect: Double)? {
        guard let template = art?["url"] as? String, template.contains("{w}"),
              let width = art?["width"] as? Int, width > 0,
              let height = art?["height"] as? Int, height > 0 else { return nil }
        let scaledHeight = Double(targetWidth) * Double(height) / Double(width)
        guard (1...4096).contains(scaledHeight) else { return nil }
        let raw = template.replacingOccurrences(of: "{w}", with: String(targetWidth))
            .replacingOccurrences(of: "{h}", with: String(Int(scaledHeight)))
            .replacingOccurrences(of: "{c}", with: "bb")
            .replacingOccurrences(of: "{f}", with: format)
        guard let url = URL(string: raw), url.scheme == "https",
              url.host?.hasSuffix(".mzstatic.com") == true else { return nil }
        return (url, Double(width) / Double(height))
    }
}
