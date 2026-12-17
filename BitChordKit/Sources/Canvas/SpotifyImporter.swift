// Parses Spotify playlist links and fetches public track lists from Spotify embed and Pathfinder.

import BitChordCore
import Foundation
import os

private let spotifyImportLog = Logger(subsystem: "com.music.bitchord", category: "SpotifyImporter")

/// Minimal track metadata extracted from a Spotify playlist page before YouTube matching.
public struct SpotifyImportTrack: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let artist: String

    public init(id: String = UUID().uuidString, title: String, artist: String) {
        self.id = id
        self.title = title
        self.artist = artist
    }
}

/// Extracted playlist title, optional cover artwork, and ordered tracks from Spotify.
public struct SpotifyImportPlaylist: Sendable {
    public let title: String
    public let thumbnailUrl: String?
    public let tracks: [SpotifyImportTrack]

    public init(title: String, thumbnailUrl: String?, tracks: [SpotifyImportTrack]) {
        self.title = title
        self.thumbnailUrl = thumbnailUrl
        self.tracks = tracks
    }
}

/// Errors raised while parsing or fetching a public Spotify playlist link.
public enum SpotifyImportError: LocalizedError, Sendable {
    case invalidLink
    case httpError(Int)
    case parseFailed
    case emptyPlaylist

    public var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "Invalid Spotify playlist link. Use an open.spotify.com/playlist/… URL or spotify:playlist:… URI."
        case .httpError(let code):
            return "Failed to load Spotify playlist (HTTP \(code))."
        case .parseFailed:
            return "Could not read Spotify playlist metadata. Make sure the playlist is public."
        case .emptyPlaylist:
            return "No tracks found in this Spotify playlist."
        }
    }
}

/// Extracts Spotify playlist IDs and fetches their tracks without requiring a Spotify user login.
public enum SpotifyImporter {
    private static let embedTrackLimit = 100
    private static let pageSize = 100
    private static let pathfinderURL = "https://api-partner.spotify.com/pathfinder/v1/query"
    private static let fetchPlaylistHash = "19ff1327c29e99c208c86d7a9d8f1929cfdf3d3202a0ff4253c821f1901aa94d"
    private static let playlistIdRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9]{22}$")
    private static let nextDataRegex = try! NSRegularExpression(
        pattern: #"<script id="__NEXT_DATA__" type="application/json">(.*?)</script>"#,
        options: [.dotMatchesLineSeparators]
    )

    /// Parses a Spotify URL or URI into a 22-character Spotify playlist ID.
    public static func extractPlaylistId(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("spotify:playlist:") {
            let raw = String(trimmed.dropFirst("spotify:playlist:".count))
            let id = raw.split(separator: "?").first.flatMap { $0.split(separator: "/").first }.map(String.init) ?? ""
            return isValidPlaylistId(id) ? id : nil
        }

        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              host == "spotify.com" || host.hasSuffix(".spotify.com") else {
            return nil
        }
        let segments = components.path.split(separator: "/").map(String.init)
        guard let playlistIndex = segments.firstIndex(of: "playlist"),
              playlistIndex + 1 < segments.count else {
            return nil
        }
        let candidate = segments[playlistIndex + 1]
        return isValidPlaylistId(candidate) ? candidate : nil
    }

    private static func isValidPlaylistId(_ candidate: String) -> Bool {
        let range = NSRange(candidate.startIndex..., in: candidate)
        return playlistIdRegex.firstMatch(in: candidate, range: range) != nil
    }

    /// Fetches playlist title, artwork, and tracks from Spotify's embed endpoint,
    /// paging past 100 tracks via the anonymous embed token when needed.
    public static func fetchPlaylistTracks(playlistId: String, session: URLSession? = nil) async throws -> SpotifyImportPlaylist {
        let activeSession = session ?? defaultSession()
        guard let embedURL = URL(string: "https://open.spotify.com/embed/playlist/\(playlistId)") else {
            throw SpotifyImportError.invalidLink
        }

        var request = URLRequest(url: embedURL)
        request.timeoutInterval = 15
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await activeSession.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            spotifyImportLog.error("Spotify embed request failed for \(playlistId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw error
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status),
              let html = String(data: data, encoding: .utf8),
              !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if status >= 400 { throw SpotifyImportError.httpError(status) }
            throw SpotifyImportError.parseFailed
        }

        let nsRange = NSRange(html.startIndex..., in: html)
        guard let match = nextDataRegex.firstMatch(in: html, range: nsRange),
              match.numberOfRanges > 1,
              let jsonRange = Range(match.range(at: 1), in: html) else {
            throw SpotifyImportError.parseFailed
        }

        let jsonString = String(html[jsonRange])
        guard let jsonData = jsonString.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw SpotifyImportError.parseFailed
        }

        let props = root["props"] as? [String: Any]
        let pageProps = props?["pageProps"] as? [String: Any]
        let state = pageProps?["state"] as? [String: Any]
        let stateData = (state?["data"] as? [String: Any])?["entity"] as? [String: Any]
            ?? (pageProps?["entity"] as? [String: Any])
        guard let entity = stateData else {
            throw SpotifyImportError.parseFailed
        }

        let playlistTitle = ((entity["name"] as? String) ?? (entity["title"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty ?? "Imported Spotify Playlist"

        let coverUrl = parseEmbedCover(entity)
        let rawTracks = (entity["trackList"] as? [[String: Any]]) ?? (entity["tracks"] as? [[String: Any]]) ?? []
        var tracks: [SpotifyImportTrack] = []
        tracks.reserveCapacity(rawTracks.count)

        for (idx, item) in rawTracks.enumerated() {
            guard let title = ((item["title"] as? String) ?? (item["name"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty else {
                continue
            }
            let artist: String
            if let subtitle = item["subtitle"] as? String, !subtitle.isEmpty {
                artist = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let artists = item["artists"] as? [[String: Any]] {
                artist = artists.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }.joined(separator: ", ")
            } else {
                artist = ""
            }
            tracks.append(SpotifyImportTrack(id: "embed-\(idx)-\(title)", title: title, artist: artist))
        }

        guard !tracks.isEmpty else {
            throw SpotifyImportError.emptyPlaylist
        }

        // The embed response stops at 100 tracks; read remaining pages with the anonymous embed token if present.
        if tracks.count >= embedTrackLimit,
           let token = ((state?["settings"] as? [String: Any])?["session"] as? [String: Any])?["accessToken"] as? String,
           !token.isEmpty {
            do {
                let extra = try await fetchRemainingTracks(
                    playlistId: playlistId,
                    token: token,
                    start: tracks.count,
                    session: activeSession
                )
                tracks.append(contentsOf: extra)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                spotifyImportLog.debug("Embed continuation skipped at offset \(tracks.count): \(error.localizedDescription, privacy: .public)")
            }
        }

        return SpotifyImportPlaylist(title: playlistTitle, thumbnailUrl: coverUrl, tracks: tracks)
    }

    // MARK: - Private

    private static func defaultSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }

    private static func parseEmbedCover(_ entity: [String: Any]) -> String? {
        if let visualIdentity = entity["visualIdentity"] as? [String: Any],
           let images = visualIdentity["image"] as? [[String: Any]],
           let first = images.first?["url"] as? String,
           !first.isEmpty {
            return first
        }
        if let coverArt = entity["coverArt"] as? [String: Any],
           let sources = coverArt["sources"] as? [[String: Any]],
           let best = sources.max(by: {
               (($0["maxWidth"] as? NSNumber)?.intValue ?? 0) < (($1["maxWidth"] as? NSNumber)?.intValue ?? 0)
           })?["url"] as? String,
           !best.isEmpty {
            return best
        }
        return nil
    }

    private static func fetchRemainingTracks(
        playlistId: String,
        token: String,
        start: Int,
        session: URLSession
    ) async throws -> [SpotifyImportTrack] {
        var extra: [SpotifyImportTrack] = []
        var offset = start
        while true {
            try Task.checkCancellation()
            var components = URLComponents(string: pathfinderURL)
            let variables = #"{"uri":"spotify:playlist:\#(playlistId)","offset":\#(offset),"limit":\#(pageSize),"enableWatchFeedEntrypoint":false}"#
            let extensions = #"{"persistedQuery":{"version":1,"sha256Hash":"\#(fetchPlaylistHash)"}}"#
            components?.queryItems = [
                URLQueryItem(name: "operationName", value: "fetchPlaylist"),
                URLQueryItem(name: "variables", value: variables),
                URLQueryItem(name: "extensions", value: extensions),
            ]
            guard let url = components?.url else { break }

            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("WebPlayer", forHTTPHeaderField: "App-platform")
            request.setValue("application/json", forHTTPHeaderField: "Accept")

            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard (200..<300).contains(status) else {
                throw SpotifyImportError.httpError(status)
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let content = ((json["data"] as? [String: Any])?["playlistV2"] as? [String: Any])?["content"] as? [String: Any],
                  let items = content["items"] as? [[String: Any]] else {
                break
            }

            for (idx, item) in items.enumerated() {
                guard let trackData = (item["itemV2"] as? [String: Any])?["data"] as? [String: Any],
                      let name = (trackData["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty else {
                    continue
                }
                let artistItems = (trackData["artists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
                let artists = artistItems
                    .compactMap { (($0["profile"] as? [String: Any])?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                extra.append(SpotifyImportTrack(id: "pf-\(offset + idx)-\(name)", title: name, artist: artists))
            }

            let total = (content["totalCount"] as? NSNumber)?.intValue ?? 0
            offset += items.count
            if items.isEmpty || (total > 0 && offset >= total) { break }
        }
        return extra
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
