import Foundation

/// A minimal ID3v2 reader for what AVFoundation hides from MP3s: the unsynchronised (`USLT`) and
/// synchronised (`SYLT`) lyrics, and the front cover (`APIC`). Never throws; anything it can't
/// make sense of is nil.
public enum ID3Reader {
    public struct Frame { public let id: String; public let body: [UInt8] }

    public static func isID3(_ bytes: [UInt8]) -> Bool {
        bytes.count > 10 && bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33
    }

    public static func frames(in bytes: [UInt8]) -> [Frame] {
        guard isID3(bytes) else { return [] }
        let version = Int(bytes[3])
        guard version == 3 || version == 4 else { return [] }
        let flags = bytes[5]
        let total = syncsafe(bytes, 6)
        var position = 10
        let end = min(bytes.count, 10 + total)
        if flags & 0x40 != 0 {  // extended header
            let size = version == 4 ? syncsafe(bytes, position) : Int(be32(bytes, position)) + 4
            position += max(size, 0)
        }
        let unsync = flags & 0x80 != 0
        var result: [Frame] = []
        while position + 10 <= end {
            guard bytes[position] != 0 else { break }
            let id = String(decoding: bytes[position..<(position + 4)], as: UTF8.self)
            let size = version == 4 ? syncsafe(bytes, position + 4) : Int(be32(bytes, position + 4))
            let frameFlags = bytes[position + 9]
            position += 10
            guard size > 0, position + size <= end else { break }
            var body = Array(bytes[position..<(position + size)])
            position += size
            if version == 4, frameFlags & 0x01 != 0, body.count > 4 { body.removeFirst(4) }  // data length
            if unsync || (version == 4 && frameFlags & 0x02 != 0) { body = removeUnsync(body) }
            result.append(Frame(id: id, body: body))
        }
        return result
    }

    /// The lyrics as LRC text: `SYLT` (rebuilt into enhanced LRC when it carries word stamps),
    /// else `USLT`.
    public static func lyricsText(in bytes: [UInt8]) -> String? {
        let all = frames(in: bytes)
        if let sylt = all.first(where: { $0.id == "SYLT" }), let text = syncedText(sylt.body) { return text }
        for frame in all where frame.id == "USLT" {
            let body = frame.body
            guard body.count > 5 else { continue }
            let encoding = body[0]
            var index = 4  // encoding + language
            index = skipTerminated(body, from: index, encoding: encoding)  // descriptor
            guard index <= body.count else { continue }
            let text = decode(Array(body[index...]), encoding: encoding).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// The first picture (front cover preferred) as image bytes.
    public static func coverData(in bytes: [UInt8]) -> Data? {
        let pictures = frames(in: bytes).filter { $0.id == "APIC" }
        var fallback: Data?
        for frame in pictures {
            let body = frame.body
            guard body.count > 4 else { continue }
            let encoding = body[0]
            var index = 1
            while index < body.count, body[index] != 0 { index += 1 }  // mime
            index += 1
            guard index < body.count else { continue }
            let type = body[index]
            index += 1
            index = skipTerminated(body, from: index, encoding: encoding)  // description
            guard index < body.count else { continue }
            let data = Data(body[index...])
            if type == 3 { return data }
            fallback = fallback ?? data
        }
        return fallback
    }

    // MARK: SYLT

    private static func syncedText(_ body: [UInt8]) -> String? {
        guard body.count > 8 else { return nil }
        let encoding = body[0]
        let milliseconds = body[4] == 2
        let contentType = body[5]
        guard milliseconds, contentType == 1 else { return nil }  // lyrics, in ms (frames: skip)
        var index = skipTerminated(body, from: 6, encoding: encoding)  // descriptor
        var entries: [(time: Int, text: String)] = []
        while index < body.count {
            let start = index
            index = skipTerminated(body, from: index, encoding: encoding)
            guard index + 4 <= body.count else { break }
            let raw = Array(body[start..<max(start, index - terminatorWidth(encoding))])
            let time = Int(be32(body, index))
            index += 4
            entries.append((time, decode(raw, encoding: encoding)))
        }
        guard !entries.isEmpty else { return nil }

        // A tagger that wrote one chunk per word leaves line breaks inside the text ("\n" starts a
        // line); chunks with none are words of the current line.
        var lines: [(start: Int, words: [(Int, String)])] = []
        for entry in entries {
            var text = entry.text
            let breaks = text.hasPrefix("\n") || text.hasPrefix("\r")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty, !breaks { continue }
            if breaks || lines.isEmpty { lines.append((entry.time, [])) }
            if !text.isEmpty { lines[lines.count - 1].words.append((entry.time, text)) }
            if entry.text.hasSuffix("\n"), !text.isEmpty { lines.append((entry.time, [])) }
        }
        lines.removeAll { $0.words.isEmpty }
        let rows: [String] = lines.map { line in
            let head = stamp(line.start, brackets: "[]")
            if line.words.count > 1 {
                return head + line.words.map { stamp($0.0, brackets: "<>") + $0.1 }.joined(separator: " ")
            }
            return head + line.words[0].1
        }
        return rows.isEmpty ? nil : rows.joined(separator: "\n")
    }

    private static func stamp(_ ms: Int, brackets: String) -> String {
        let body = String(format: "%02d:%02d.%02d", ms / 60_000, (ms / 1000) % 60, (ms % 1000) / 10)
        return brackets == "[]" ? "[" + body + "]" : "<" + body + ">"
    }

    // MARK: Bytes

    private static func terminatorWidth(_ encoding: UInt8) -> Int { (encoding == 1 || encoding == 2) ? 2 : 1 }

    private static func skipTerminated(_ body: [UInt8], from: Int, encoding: UInt8) -> Int {
        var index = from
        if terminatorWidth(encoding) == 2 {
            while index + 1 < body.count, !(body[index] == 0 && body[index + 1] == 0) { index += 2 }
            return index + 2
        }
        while index < body.count, body[index] != 0 { index += 1 }
        return index + 1
    }

    private static func decode(_ bytes: [UInt8], encoding: UInt8) -> String {
        switch encoding {
        case 1:
            if bytes.starts(with: [0xFE, 0xFF]) { return String(bytes: bytes.dropFirst(2), encoding: .utf16BigEndian) ?? "" }
            if bytes.starts(with: [0xFF, 0xFE]) { return String(bytes: bytes.dropFirst(2), encoding: .utf16LittleEndian) ?? "" }
            return String(bytes: bytes, encoding: .utf16) ?? ""
        case 2: return String(bytes: bytes, encoding: .utf16BigEndian) ?? ""
        case 3: return String(decoding: bytes, as: UTF8.self)
        default: return String(bytes: bytes, encoding: .isoLatin1) ?? ""
        }
    }

    private static func syncsafe(_ b: [UInt8], _ o: Int) -> Int {
        guard o + 4 <= b.count else { return 0 }
        return Int(b[o] & 0x7F) << 21 | Int(b[o + 1] & 0x7F) << 14 | Int(b[o + 2] & 0x7F) << 7 | Int(b[o + 3] & 0x7F)
    }

    private static func be32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        return UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
    }

    private static func removeUnsync(_ body: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(body.count)
        var i = 0
        while i < body.count {
            out.append(body[i])
            if body[i] == 0xFF, i + 1 < body.count, body[i + 1] == 0 { i += 1 }
            i += 1
        }
        return out
    }
}
