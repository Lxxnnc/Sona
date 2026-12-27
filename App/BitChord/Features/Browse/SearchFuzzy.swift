import BitChordCore
import Foundation

/// Finds the song a half-typed or misspelled query is after, so it can lead the results.
enum SearchFuzzy {
    static func bestSong(in songs: [Song], for query: String) -> Song? {
        let wanted = normalize(query)
        guard wanted.count >= 3 else { return nil }
        var best: (song: Song, score: Double)?
        for song in songs {
            let title = normalize(song.title)
            guard !title.isEmpty else { continue }
            // A query still being typed matches the start of the title; compare like with like.
            let head = String(title.prefix(max(wanted.count, 1)))
            let score = max(similarity(wanted, title), similarity(wanted, head))
            if score > (best?.score ?? 0) { best = (song, score) }
        }
        guard let best, best.score >= 0.72 else { return nil }
        return best.song
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }

    private static func similarity(_ a: String, _ b: String) -> Double {
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 0 }
        return 1 - Double(distance(Array(a), Array(b))) / Double(longest)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = row
        }
        return previous[b.count]
    }
}
