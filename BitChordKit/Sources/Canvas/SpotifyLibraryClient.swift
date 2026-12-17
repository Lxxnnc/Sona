// Reads the user's Spotify playlists and track lists via Spotify's Pathfinder GraphQL API.

import BitChordCore
import Foundation
import os

private let spotifyLibraryLog = Logger(subsystem: "com.music.bitchord", category: "SpotifyLibrary")

/// Browse constants for Spotify playlists rendered inside BitChord's detail pages.
public enum SpotifyBrowse {
    public static let playlistPrefix = "spotify:playlist:"
    public static let likedId = "liked"
    public static let likedCoverUrl = "https://misc.scdn.co/liked-songs/liked-songs-640.png"

    public static func playlistBrowseId(_ id: String) -> String {
        playlistPrefix + id
    }

    public static func playlistId(from browseId: String) -> String? {
        guard browseId.hasPrefix(playlistPrefix) else { return nil }
        let id = String(browseId.dropFirst(playlistPrefix.count))
        return id.isEmpty ? nil : id
    }
}

/// One Spotify playlist (or the synthetic Liked Songs entry) shown in the Spotify library screen.
public struct SpotifyPlaylist: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var owner: String
    public var coverUrl: String?
    public var trackCount: Int

    public init(id: String, name: String, owner: String, coverUrl: String? = nil, trackCount: Int = 0) {
        self.id = id
        self.name = name
        self.owner = owner
        self.coverUrl = coverUrl
        self.trackCount = trackCount
    }
}

/// One Spotify track entry parsed from Pathfinder before YouTube Music matching.
public struct SpotifyTrack: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String?
    public var durationSec: Int?
    public var thumbnailUrl: String?
    public var isExplicit: Bool

    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        durationSec: Int? = nil,
        thumbnailUrl: String? = nil,
        isExplicit: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.durationSec = durationSec
        self.thumbnailUrl = thumbnailUrl
        self.isExplicit = isExplicit
    }
}

/// Failures raised while reading the user's Spotify library.
public enum SpotifyLibraryError: LocalizedError, Sendable {
    case notConnected
    case invalidResponse
    case httpError(Int)
    case apiError(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Spotify is not connected. Sign in with Spotify or set your sp_dc token first."
        case .invalidResponse:
            return "Spotify returned an unreadable response."
        case .httpError(let code):
            return "Spotify returned HTTP \(code)."
        case .apiError(let message):
            return message
        }
    }
}

/// Fetches the signed-in listener's Spotify playlists and tracks through Pathfinder GraphQL.
/// Ignores the Spotify Canvas disable switch so Spotify Library works whenever a session is linked.
public actor SpotifyLibraryClient {
    private static let gqlEndpoint = "https://api-partner.spotify.com/pathfinder/v2/query"

    // Pathfinder persisted query hashes from Spotify's web player (matching Android SpotifyLibrary.kt).
    private static let libraryHash = "973e511ca44261fda7eebac8b653155e7caee3675abb4fb110cc1b8c78b091c3"
    private static let playlistHash = "346811f856fb0b7e4f6c59f8ebea78dd081c6e2fb01b77c954b26259d5fc6763"
    private static let likedHash = "087278b20b743578a6262c2b0b4bcd20d879c503cc359a2285baf083ef944240"

    private let tokens: CanvasSpotifyTokenStore
    private let session: URLSession

    public init(tokens: CanvasSpotifyTokenStore, session: URLSession? = nil) {
        self.tokens = tokens
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: configuration)
        }
    }

    /// Loads the user's saved playlists from `libraryV3`, paginated in steps of 50.
    public func playlists() async throws -> [SpotifyPlaylist] {
        var collected: [SpotifyPlaylist] = []
        var offset = 0
        var total = Int.max
        while offset < total {
            let root = try await query(
                operation: "libraryV3",
                hash: Self.libraryHash,
                variables: [
                    "filters": ["Playlists"],
                    "order": NSNull(),
                    "textFilter": "",
                    "features": ["LIKED_SONGS", "YOUR_EPISODES_V2", "PRERELEASES", "EVENTS"],
                    "limit": 50,
                    "offset": offset,
                    "flatten": false,
                    "expandedFolders": [],
                    "folderUri": NSNull(),
                    "includeFoldersWhenFlattening": true,
                ]
            )
            let library = (((root["data"] as? [String: Any])?["me"] as? [String: Any])?["libraryV3"] as? [String: Any])
            let paging = (library?["pagingInfo"] as? [String: Any])
            total = (paging?["totalCount"] as? NSNumber)?.intValue ?? 0
            let items = library?["items"] as? [[String: Any]] ?? []
            if items.isEmpty { break }

            for item in items {
                guard let playlist = Self.parseLibraryPlaylist(item) else { continue }
                collected.append(playlist)
            }
            offset += items.count
        }
        return collected
    }

    /// Best-effort high-resolution cover lookup for a playlist or Liked Songs.
    public func cover(playlistId: String) async -> String? {
        if playlistId == SpotifyBrowse.likedId {
            return SpotifyBrowse.likedCoverUrl
        }
        do {
            let root = try await query(
                operation: "fetchPlaylist",
                hash: Self.playlistHash,
                variables: [
                    "uri": "spotify:playlist:\(playlistId)",
                    "offset": 0,
                    "limit": 0,
                    "enableWatchFeedEntrypoint": false,
                ]
            )
            let playlistV2 = (root["data"] as? [String: Any])?["playlistV2"] as? [String: Any]
            let images = playlistV2?["images"] as? [String: Any]
            return Self.largestSource(images?["items"] as? [[String: Any]])
        } catch {
            spotifyLibraryLog.debug("Spotify cover lookup failed for \(playlistId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Streams tracks from a playlist or Liked Songs, invoking `onPage` after each batch.
    @discardableResult
    public func tracks(
        playlistId: String,
        onPage: @Sendable ([SpotifyTrack]) async -> Void = { _ in }
    ) async throws -> [SpotifyTrack] {
        var all: [SpotifyTrack] = []
        var offset = 0
        var total = Int.max
        let liked = playlistId == SpotifyBrowse.likedId

        while offset < total {
            try Task.checkCancellation()
            let parsed: (tracks: [SpotifyTrack], rawCount: Int, totalCount: Int)
            if liked {
                let root = try await query(
                    operation: "fetchLibraryTracks",
                    hash: Self.likedHash,
                    variables: [
                        "offset": offset,
                        "limit": 100,
                    ]
                )
                parsed = Self.parseLikedPage(root)
            } else {
                let root = try await query(
                    operation: "fetchPlaylist",
                    hash: Self.playlistHash,
                    variables: [
                        "uri": "spotify:playlist:\(playlistId)",
                        "offset": offset,
                        "limit": 100,
                        "enableWatchFeedEntrypoint": false,
                    ]
                )
                parsed = Self.parsePlaylistPage(root)
            }
            total = parsed.totalCount
            if !parsed.tracks.isEmpty {
                all.append(contentsOf: parsed.tracks)
                await onPage(parsed.tracks)
            }
            if parsed.rawCount == 0 { break }
            offset += parsed.rawCount
        }
        return all
    }

    // MARK: - Transport

    private func query(operation: String, hash: String, variables: [String: Any]) async throws -> [String: Any] {
        do {
            return try await performQuery(operation: operation, hash: hash, variables: variables, retryingUnauthorized: true)
        } catch let error as SpotifyLibraryError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            spotifyLibraryLog.error("Spotify Pathfinder \(operation, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    private func performQuery(
        operation: String,
        hash: String,
        variables: [String: Any],
        retryingUnauthorized: Bool
    ) async throws -> [String: Any] {
        guard let bearer = await tokens.accessToken(respectingDisableSwitch: false), !bearer.isEmpty else {
            throw SpotifyLibraryError.notConnected
        }
        let clientToken = await tokens.clientToken(respectingDisableSwitch: false)
        guard let url = URL(string: Self.gqlEndpoint) else {
            throw SpotifyLibraryError.invalidResponse
        }
        let payload: [String: Any] = [
            "operationName": operation,
            "variables": variables,
            "extensions": [
                "persistedQuery": [
                    "version": 1,
                    "sha256Hash": hash,
                ]
            ],
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("WebPlayer", forHTTPHeaderField: "app-platform")
        request.setValue("https://open.spotify.com", forHTTPHeaderField: "Origin")
        request.setValue("https://open.spotify.com/", forHTTPHeaderField: "Referer")
        request.setValue(CanvasHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        if let clientToken, !clientToken.isEmpty {
            request.setValue(clientToken, forHTTPHeaderField: "Client-Token")
        }
        request.httpBody = bodyData

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        if status == 401 && retryingUnauthorized {
            await tokens.reset()
            return try await performQuery(operation: operation, hash: hash, variables: variables, retryingUnauthorized: false)
        }
        guard (200..<300).contains(status) else {
            throw SpotifyLibraryError.httpError(status)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpotifyLibraryError.invalidResponse
        }
        if let errors = json["errors"] as? [[String: Any]], !errors.isEmpty, json["data"] == nil {
            let message = errors.compactMap { $0["message"] as? String }.joined(separator: "; ")
            throw SpotifyLibraryError.apiError(message.isEmpty ? "Spotify query failed." : message)
        }
        return json
    }

    // MARK: - Parsers

    private static func parseLibraryPlaylist(_ item: [String: Any]) -> SpotifyPlaylist? {
        guard let node = item["item"] as? [String: Any],
              let data = node["data"] as? [String: Any],
              let typename = data["__typename"] as? String,
              typename == "Playlist" else {
            return nil
        }
        let uri = (node["_uri"] as? String) ?? (data["uri"] as? String) ?? ""
        let prefix = "spotify:playlist:"
        guard uri.hasPrefix(prefix) else { return nil }
        let id = String(uri.dropFirst(prefix.count))
        guard !id.isEmpty, let name = data["name"] as? String, !name.isEmpty else { return nil }
        let ownerData = (data["ownerV2"] as? [String: Any])?["data"] as? [String: Any]
        let owner = (ownerData?["name"] as? String) ?? ""
        let images = data["images"] as? [String: Any]
        let cover = largestSource(images?["items"] as? [[String: Any]])
        return SpotifyPlaylist(id: id, name: name, owner: owner, coverUrl: cover, trackCount: 0)
    }

    private static func parsePlaylistPage(_ root: [String: Any]) -> (tracks: [SpotifyTrack], rawCount: Int, totalCount: Int) {
        let playlistV2 = (root["data"] as? [String: Any])?["playlistV2"] as? [String: Any]
        let content = playlistV2?["content"] as? [String: Any]
        let total = (content?["totalCount"] as? NSNumber)?.intValue ?? 0
        let items = content?["items"] as? [[String: Any]] ?? []
        var tracks: [SpotifyTrack] = []
        for item in items {
            let itemV2 = item["itemV2"] as? [String: Any]
            let data = itemV2?["data"] as? [String: Any]
            if let track = parseTrackObject(data, wrapper: itemV2) {
                tracks.append(track)
            }
        }
        return (tracks, items.count, total)
    }

    private static func parseLikedPage(_ root: [String: Any]) -> (tracks: [SpotifyTrack], rawCount: Int, totalCount: Int) {
        let library = ((root["data"] as? [String: Any])?["me"] as? [String: Any])?["library"] as? [String: Any]
        let container = library?["tracks"] as? [String: Any]
        let total = (container?["totalCount"] as? NSNumber)?.intValue ?? 0
        let items = container?["items"] as? [[String: Any]] ?? []
        var tracks: [SpotifyTrack] = []
        for item in items {
            let wrapper = item["track"] as? [String: Any]
            let data = wrapper?["data"] as? [String: Any]
            if let track = parseTrackObject(data, wrapper: wrapper) {
                tracks.append(track)
            }
        }
        return (tracks, items.count, total)
    }

    private static func parseTrackObject(_ data: [String: Any]?, wrapper: [String: Any]?) -> SpotifyTrack? {
        guard let data,
              (data["__typename"] as? String) == "Track",
              let name = data["name"] as? String,
              !name.isEmpty else {
            return nil
        }
        let uri = (wrapper?["_uri"] as? String) ?? (data["uri"] as? String) ?? ""
        let id: String
        if let last = uri.split(separator: ":").last, !last.isEmpty {
            id = String(last)
        } else {
            id = UUID().uuidString
        }
        let artistItems = (data["artists"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
        let artists = artistItems
            .compactMap { (($0["profile"] as? [String: Any])?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let albumOfTrack = data["albumOfTrack"] as? [String: Any]
        let albumName = albumOfTrack?["name"] as? String
        let coverArt = albumOfTrack?["coverArt"] as? [String: Any]
        let sources = coverArt?["sources"] as? [[String: Any]]
        let coverUrl = largestSource(sources)
        let durationMs = ((data["duration"] as? [String: Any])?["totalMilliseconds"] as? NSNumber)?.intValue
        let durationSec = durationMs.map { $0 / 1000 }.flatMap { $0 > 0 ? $0 : nil }
        let contentRating = (data["contentRating"] as? [String: Any])?["label"] as? String
        let isExplicit = contentRating == "EXPLICIT"

        return SpotifyTrack(
            id: id,
            title: name,
            artist: artists,
            album: albumName,
            durationSec: durationSec,
            thumbnailUrl: coverUrl,
            isExplicit: isExplicit
        )
    }

    private static func largestSource(_ items: [[String: Any]]?) -> String? {
        guard let items, !items.isEmpty else { return nil }
        // Handles both `images.items[].sources[]` and `coverArt.sources[]`.
        let candidateSources: [[String: Any]]
        if let first = items.first, first["sources"] != nil {
            candidateSources = first["sources"] as? [[String: Any]] ?? []
        } else {
            candidateSources = items
        }
        return candidateSources
            .max {
                let a = ($0["width"] as? NSNumber)?.intValue ?? 0
                let b = ($1["width"] as? NSNumber)?.intValue ?? 0
                return a < b
            }?["url"] as? String
    }
}
