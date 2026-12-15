import Foundation

/// How the lyrics are set, from Settings → Lyrics style: the size of the words, the room between
/// two lines, how strongly the lines away from the one sung blur, how strongly a held word glows
/// and how far its letters rise. 1 is the app's own look for blur, glow and wave.
struct LyricsLookValues: Equatable, Codable {
    /// In points, as Apple Music sets it: 30 is the app's own size.
    var size: Double = 30
    /// Between two lines, in points: 24 is the app's own.
    var spacing: Double = 24
    var blur: Double = 1
    var glow: Double = 1
    var wave: Double = 1

    static let ranges = (size: 22.0...40.0, spacing: 12.0...40.0, blur: 0.0...2.0, glow: 0.0...2.0, wave: 0.0...2.0)

    var clamped: LyricsLookValues {
        func hold(_ value: Double, _ range: ClosedRange<Double>) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
        }
        return LyricsLookValues(size: hold(size, Self.ranges.size), spacing: hold(spacing, Self.ranges.spacing),
                                blur: hold(blur, Self.ranges.blur), glow: hold(glow, Self.ranges.glow),
                                wave: hold(wave, Self.ranges.wave))
    }
}

/// The saved look, readable from any thread. Lyric rows read it as they are built.
final class LyricsLook: @unchecked Sendable {
    static let shared = LyricsLook()

    static let presets: [(name: String, values: LyricsLookValues)] = [
        ("Default", LyricsLookValues(size: 30, spacing: 24, blur: 1, glow: 1, wave: 1)),
        ("Large", LyricsLookValues(size: 36, spacing: 28, blur: 1, glow: 1, wave: 1)),
        ("Compact", LyricsLookValues(size: 25, spacing: 16, blur: 1, glow: 1, wave: 1)),
        ("Calm", LyricsLookValues(size: 30, spacing: 24, blur: 0, glow: 0, wave: 0)),
        ("Vivid", LyricsLookValues(size: 32, spacing: 26, blur: 1.4, glow: 1.6, wave: 1.8)),
    ]

    private let key = "lyricsLook"
    private let lock = NSLock()
    private var stored: LyricsLookValues

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode(LyricsLookValues.self, from: data) {
            stored = saved.clamped
        } else {
            stored = LyricsLookValues()
        }
    }

    static var values: LyricsLookValues { shared.values }
    var values: LyricsLookValues {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set {
            lock.lock(); stored = newValue.clamped; let saved = stored; lock.unlock()
            if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    /// The size as a share of the app's own 30 pt.
    static var sizeScale: CGFloat { CGFloat(values.size / 30) }
}
