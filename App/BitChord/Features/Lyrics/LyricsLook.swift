import Foundation
import UIKit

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
    /// Which of ``LyricsLook/palettes`` colours the words; nil or 0 is white.
    var color: Int? = nil
    /// A steady halo around the line being sung, 0 for none (nil is none, the app's own look).
    var halo: Double? = nil

    static let ranges = (size: 22.0...48.0, spacing: 12.0...48.0, blur: 0.0...3.0, glow: 0.0...4.0, wave: 0.0...4.0, halo: 0.0...2.0)

    var clamped: LyricsLookValues {
        func hold(_ value: Double, _ range: ClosedRange<Double>) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
        }
        return LyricsLookValues(size: hold(size, Self.ranges.size), spacing: hold(spacing, Self.ranges.spacing),
                                blur: hold(blur, Self.ranges.blur), glow: hold(glow, Self.ranges.glow),
                                wave: hold(wave, Self.ranges.wave),
                                color: color.map { min(max($0, 0), LyricsLook.palettes.count - 1) },
                                halo: halo.map { hold($0, Self.ranges.halo) })
    }
}

/// The saved look, readable from any thread. Lyric rows read it as they are built.
final class LyricsLook: @unchecked Sendable {
    static let shared = LyricsLook()

    /// The word colours: a name and the colour at the start and the end of the line (a sweep
    /// across it). Rainbow runs the whole hue wheel instead.
    static let palettes: [(name: String, from: UIColor, to: UIColor, rainbow: Bool)] = [
        ("White", .white, .white, false),
        ("Pink", UIColor(red: 1, green: 0.45, blue: 0.75, alpha: 1), UIColor(red: 1, green: 0.6, blue: 0.85, alpha: 1), false),
        ("Cyan", UIColor(red: 0.4, green: 0.92, blue: 1, alpha: 1), UIColor(red: 0.55, green: 0.8, blue: 1, alpha: 1), false),
        ("Violet", UIColor(red: 0.75, green: 0.55, blue: 1, alpha: 1), UIColor(red: 0.9, green: 0.6, blue: 1, alpha: 1), false),
        ("Gold", UIColor(red: 1, green: 0.82, blue: 0.35, alpha: 1), UIColor(red: 1, green: 0.65, blue: 0.3, alpha: 1), false),
        ("Mint", UIColor(red: 0.5, green: 1, blue: 0.75, alpha: 1), UIColor(red: 0.45, green: 0.95, blue: 1, alpha: 1), false),
        ("Sunset", UIColor(red: 1, green: 0.55, blue: 0.7, alpha: 1), UIColor(red: 1, green: 0.78, blue: 0.35, alpha: 1), false),
        ("Ocean", UIColor(red: 0.35, green: 0.95, blue: 1, alpha: 1), UIColor(red: 0.7, green: 0.5, blue: 1, alpha: 1), false),
        ("Rainbow", .white, .white, true),
    ]

    /// The colour of character `index` of `count` in the line.
    static func color(at index: Int, of count: Int) -> UIColor {
        let palette = palettes[min(max(values.color ?? 0, 0), palettes.count - 1)]
        let t = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
        if palette.rainbow { return UIColor(hue: 0.92 * t, saturation: 0.55, brightness: 1, alpha: 1) }
        var a: CGFloat = 0, b: CGFloat = 0, c: CGFloat = 0, d: CGFloat = 0
        var e: CGFloat = 0, f: CGFloat = 0, g: CGFloat = 0, h: CGFloat = 0
        palette.from.getRed(&a, green: &b, blue: &c, alpha: &d)
        palette.to.getRed(&e, green: &f, blue: &g, alpha: &h)
        return UIColor(red: a + (e - a) * t, green: b + (f - b) * t, blue: c + (g - c) * t, alpha: 1)
    }

    static var isWhite: Bool { (values.color ?? 0) == 0 }

    static let presets: [(name: String, values: LyricsLookValues)] = [
        ("Default", LyricsLookValues(size: 30, spacing: 24, blur: 1, glow: 2.2, wave: 1.6, halo: 0.7)),
        ("Large", LyricsLookValues(size: 36, spacing: 28, blur: 1, glow: 1, wave: 1)),
        ("Compact", LyricsLookValues(size: 25, spacing: 16, blur: 1, glow: 1, wave: 1)),
        ("Calm", LyricsLookValues(size: 30, spacing: 24, blur: 0, glow: 0, wave: 0)),
        ("Vivid", LyricsLookValues(size: 32, spacing: 26, blur: 1.4, glow: 1.6, wave: 1.8)),
        ("Dreamy", LyricsLookValues(size: 34, spacing: 30, blur: 1.8, glow: 3, wave: 3, color: 1, halo: 1.1)),
        ("Neon", LyricsLookValues(size: 34, spacing: 28, blur: 1.5, glow: 3.5, wave: 3, color: 2, halo: 1.5)),
        ("Aurora", LyricsLookValues(size: 36, spacing: 30, blur: 2, glow: 3.5, wave: 3.5, color: 8, halo: 1.3)),
        ("Golden", LyricsLookValues(size: 36, spacing: 30, blur: 1.6, glow: 3, wave: 2.5, color: 4, halo: 1.2)),
        ("Max", LyricsLookValues(size: 42, spacing: 34, blur: 2.4, glow: 4, wave: 4, color: 7, halo: 2)),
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
