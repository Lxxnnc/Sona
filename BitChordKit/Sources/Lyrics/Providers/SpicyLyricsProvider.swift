// Fetches word-, line-, or static lyrics from the Spicy Lyrics Developer API using a user-supplied key.

import BitChordCore
import Foundation

/// Word-, line-, and static lyrics from the Spicy Lyrics Developer API (`https://api.spicylyrics.org`).
///
/// Resolves matching Spotify track IDs directly via `/v1/tracks/search` using track metadata and
/// then fetches `/v1/lyrics/<spotifyId>` with the listener's own Bearer key (no Spotify session
/// cookie required). Without an API key set, returns `nil` immediately without network traffic.
public struct SpicyLyricsProvider: LyricsProvider {
    private static let searchEndpoint = "https://api.spicylyrics.org/v1/tracks/search"
    private static let lyricsBase = "https://api.spicylyrics.org/v1/lyrics/"

    private let http: LyricsHTTP

    public init(session: URLSession = BitChordHTTP.session) {
        http = LyricsHTTP(session: session)
    }

    public func lyrics(for request: LyricsProviderRequest) async throws -> LyricsProviderAnswer? {
        do {
            let apiKey = request.spicyLyricsApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !apiKey.kIsBlank, !request.title.kIsBlank else { return nil }

            let trackIds = await findSpotifyIds(for: request, bearer: apiKey)
            for spotifyId in trackIds {
                if Task.isCancelled { return nil }
                guard let url = URL(string: Self.lyricsBase + spotifyId),
                      let body = await http.getBearer(url, bearer: apiKey) else {
                    continue
                }
                if let lines = Self.parse(body), !lines.isEmpty {
                    return LyricsProviderAnswer(lines: lines)
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    private func findSpotifyIds(for request: LyricsProviderRequest, bearer: String) async -> [String] {
        let title = String(request.title.kTrimmed.prefix(200))
        guard !title.isEmpty else { return [] }
        var query: [(String, String)] = [
            ("title", title),
            ("limit", "5"),
        ]
        let artist = String(request.artist.kTrimmed.prefix(200))
        if !artist.isEmpty {
            query.append(("artist", artist))
        }
        if let album = request.album?.kTrimmed, !album.isEmpty {
            query.append(("album", String(album.prefix(200))))
        }
        let seconds = Double(request.durationMs) / 1000.0
        if seconds > 0, seconds <= 86_400 {
            query.append(("duration", String(format: "%.3f", seconds)))
        }
        guard let url = LyricsURL.make(Self.searchEndpoint, query),
              let body = await http.getBearer(url, bearer: bearer) else {
            return []
        }
        return Self.parseSearchIds(body)
    }

    static func parseSearchIds(_ body: String) -> [String] {
        guard let root = LyricsJSON.parse(body)?.object,
              let results = (root["Body"]?.object ?? root)["results"]?.array else {
            return []
        }
        var ids: [String] = []
        for entry in results {
            guard let item = entry.object, item["tier"]?.content == "exact" else { continue }
            var candidates: [String] = []
            if let primary = item["id"]?.content {
                candidates.append(primary)
            }
            if let variants = item["variants"]?.array {
                for variant in variants {
                    if let variantId = variant["id"]?.content {
                        candidates.append(variantId)
                    }
                }
            }
            for id in candidates where isSpotifyTrackId(id) && !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids
    }

    static func parse(_ body: String) -> [LyricLine]? {
        guard let root = LyricsJSON.parse(body)?.object else { return nil }
        let payload = root["Body"]?.object ?? root
        let type = (payload["Type"]?.content ?? "").lowercased()

        switch type {
        case "syllable":
            return parseSyllableLines(payload["Content"]?.array)
        case "line":
            return parseLineSynced(payload["Content"]?.array)
        case "static":
            return parseStaticLines(payload["Lines"]?.array)
        default:
            return nil
        }
    }

    private static func parseSyllableLines(_ items: [LyricsJSON]?) -> [LyricLine]? {
        guard let items else { return nil }
        var out: [LyricLine] = []
        for item in items {
            guard let object = item.object,
                  let leadObj = object["Lead"]?.object,
                  let leadSyllables = leadObj["Syllables"]?.array else {
                continue
            }
            let alignment: LyricAlignment = object["OppositeAligned"] == .bool(true) ? .end : .start
            let (leadText, leadWords, leadStartMs, leadEndMs) = parseSyllableGroup(
                leadSyllables,
                fallbackStartSec: leadObj["StartTime"]?.double,
                fallbackEndSec: leadObj["EndTime"]?.double
            )
            guard !leadText.isEmpty, let startMs = leadStartMs else { continue }

            var backgroundLine: LyricLine?
            if let bgGroups = object["Background"]?.array {
                for bgEntry in bgGroups {
                    guard let bgObj = bgEntry.object,
                          let bgSyllables = bgObj["Syllables"]?.array else { continue }
                    let (bgText, bgWords, bgStart, bgEnd) = parseSyllableGroup(
                        bgSyllables,
                        fallbackStartSec: bgObj["StartTime"]?.double,
                        fallbackEndSec: bgObj["EndTime"]?.double
                    )
                    if !bgText.isEmpty, let bgStart {
                        backgroundLine = LyricLine(
                            timeMs: bgStart,
                            text: bgText,
                            words: bgWords,
                            sungUntilMs: bgEnd,
                            alignment: alignment
                        )
                        break
                    }
                }
            }

            out.append(
                LyricLine(
                    timeMs: startMs,
                    text: leadText,
                    words: leadWords,
                    sungUntilMs: leadEndMs,
                    background: backgroundLine,
                    alignment: alignment
                )
            )
        }
        return out.kSortedBy(\.timeMs).withInstrumentalGaps().nonEmpty
    }

    private static func parseSyllableGroup(
        _ rawSyllables: [LyricsJSON],
        fallbackStartSec: Double?,
        fallbackEndSec: Double?
    ) -> (text: String, words: [LyricWord], startMs: Int?, endMs: Int?) {
        var words: [LyricWord] = []
        var buffer = ""
        var wordStartMs = 0
        var wordEndMs = 0

        for entry in rawSyllables {
            guard let obj = entry.object,
                  let rawText = obj["Text"]?.content,
                  let startSec = obj["StartTime"]?.double,
                  let endSec = obj["EndTime"]?.double else {
                continue
            }
            let cleaned = stripZeroWidth(rawText).kTrimmed
            guard !cleaned.isEmpty else { continue }

            let sMs = secondsToMs(startSec)
            let eMs = max(sMs, secondsToMs(endSec))
            let isPartOfWord = obj["IsPartOfWord"] == .bool(true)

            if buffer.isEmpty {
                wordStartMs = sMs
            }
            buffer += cleaned
            wordEndMs = eMs

            if !isPartOfWord {
                words.append(LyricWord(startMs: wordStartMs, endMs: wordEndMs, text: buffer))
                buffer = ""
            }
        }
        if !buffer.isEmpty {
            words.append(LyricWord(startMs: wordStartMs, endMs: wordEndMs, text: buffer))
        }

        let joinedText = words.map(\.text).joined(separator: " ")
        let startMs = words.first?.startMs ?? fallbackStartSec.map(secondsToMs)
        let endMs = words.last?.endMs ?? fallbackEndSec.map(secondsToMs)
        return (joinedText, words, startMs, endMs)
    }

    private static func parseLineSynced(_ items: [LyricsJSON]?) -> [LyricLine]? {
        guard let items else { return nil }
        var out: [LyricLine] = []
        for item in items {
            guard let obj = item.object,
                  let rawText = obj["Text"]?.content,
                  let startSec = obj["StartTime"]?.double else {
                continue
            }
            let cleaned = stripZeroWidth(rawText).kTrimmed
            guard !cleaned.isEmpty else { continue }
            let startMs = secondsToMs(startSec)
            let endMs = obj["EndTime"]?.double.map { max(startMs, secondsToMs($0)) }
            let alignment: LyricAlignment = obj["OppositeAligned"] == .bool(true) ? .end : .start
            out.append(LyricLine(timeMs: startMs, text: cleaned, sungUntilMs: endMs, alignment: alignment))
        }
        return out.kSortedBy(\.timeMs).withInstrumentalGaps().nonEmpty
    }

    private static func parseStaticLines(_ items: [LyricsJSON]?) -> [LyricLine]? {
        guard let items else { return nil }
        let out: [LyricLine] = items.compactMap { item in
            guard let raw = item["Text"]?.content else { return nil }
            let cleaned = stripZeroWidth(raw).kTrimmed
            return cleaned.isEmpty ? nil : LyricLine(timeMs: 0, text: cleaned)
        }
        return out.nonEmpty
    }

    private static func secondsToMs(_ seconds: Double) -> Int {
        Int((seconds * 1000.0).rounded())
    }

    private static func stripZeroWidth(_ value: String) -> String {
        value.replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
    }

    private static func isSpotifyTrackId(_ value: String) -> Bool {
        value.count == 22 && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
