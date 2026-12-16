import BitChordCore
import Foundation
import Lyrics
import MediaPlayer
import Playback
import SwiftUI
import UIKit

/// A lock-screen style where the lyrics are a text conversation: the cover the lock screen shows is
/// drawn as chat bubbles, and a new one goes out whenever the sung line changes. The earlier lines
/// stay above it, dimmed, and a typing bubble waits for the next. Switched by `lockMessagesStyle`.
@MainActor
final class LockMessages {
    static let key = "lockMessagesStyle"

    private weak var app: AppModel?
    private var timer: Timer?
    private var shown: (song: String, index: Int)?
    private var active = false

    func follow(app: AppModel) {
        self.app = app
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func clear() {
        guard active else { return }
        active = false
        shown = nil
        app?.player.engine.nowPlayingArtworkOverride = nil
    }

    private func tick() {
        guard let app else { return }
        guard UserDefaults.standard.bool(forKey: Self.key), let song = app.player.currentSong else { return clear() }
        let lines = app.currentLyrics.session.lines ?? []
        guard PlayerLyricLine.isSynced(lines) else { return clear() }
        let ms = Int(app.player.position * 1000)
        let adjusted = LyricsOffset.adjustedPosition(
            positionMs: ms, offsetMs: app.settings.lyricsOffsetMs + SingRuntime.shared.lyricsShiftMs)
        guard let index = lines.lastIndex(where: { $0.timeMs <= adjusted }) else { return clear() }
        // A gap or empty line keeps the last message on screen.
        var spoken = index
        while spoken >= 0, lines[spoken].isGap || lines[spoken].text.trimmingCharacters(in: .whitespaces).isEmpty { spoken -= 1 }
        guard spoken >= 0 else { return clear() }
        if let shown, shown.song == song.videoId, shown.index == spoken { return }
        shown = (song.videoId, spoken)
        active = true
        let texts = (max(0, spoken - 3)...spoken).map { lines[$0].text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let firstIndex = max(0, spoken - 3)
        let hasNext = spoken + 1 < lines.count
        let image = Self.render(texts: texts, firstIndex: firstIndex, header: "\(song.title) · \(song.artist)", typing: hasNext)
        app.player.engine.nowPlayingArtworkOverride = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    /// 900x900: black, a small caption, then the bubbles. Even lines come in grey on the left, odd ones go out blue on the right.
    static func render(texts: [String], firstIndex: Int, header: String, typing: Bool) -> UIImage {
        let side: CGFloat = 900
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let font = UIFont.systemFont(ofSize: 46, weight: .regular)
        let maxText = side * 0.62
        let pad: CGFloat = 30, gap: CGFloat = 22
        struct Bubble { var text: String; var size: CGSize; var right: Bool; var dim: CGFloat }
        var bubbles: [Bubble] = []
        for (n, text) in texts.enumerated() {
            let rect = (text as NSString).boundingRect(
                with: CGSize(width: maxText, height: 1000), options: [.usesLineFragmentOrigin],
                attributes: [.font: font], context: nil)
            let size = CGSize(width: ceil(rect.width) + pad * 2, height: ceil(rect.height) + pad * 1.4)
            bubbles.append(Bubble(text: text, size: size, right: (firstIndex + n) % 2 == 1, dim: n == texts.count - 1 ? 1 : 0.5))
        }
        let typingH: CGFloat = typing ? 84 + gap : 0
        let top: CGFloat = 120, bottomLimit = side - 40
        while bubbles.count > 1, top + bubbles.reduce(0, { $0 + $1.size.height + gap }) + typingH > bottomLimit { bubbles.removeFirst() }
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            (header as NSString).draw(in: CGRect(x: 40, y: 44, width: side - 80, height: 40), withAttributes: [
                .font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor(white: 0.62, alpha: 1), .paragraphStyle: para])
            var y = top
            for b in bubbles {
                let x = b.right ? side - 40 - b.size.width : 40
                let rect = CGRect(origin: CGPoint(x: x, y: y), size: b.size)
                let fill = b.right ? UIColor(red: 0.24, green: 0.30, blue: 0.95, alpha: b.dim) : UIColor(white: 0.17, alpha: 1)
                fill.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 42).fill()
                (b.text as NSString).draw(in: rect.insetBy(dx: pad, dy: pad * 0.7), withAttributes: [
                    .font: font, .foregroundColor: UIColor(white: 1, alpha: b.right ? b.dim : (b.dim == 1 ? 1 : 0.6))])
                y += b.size.height + gap
            }
            if typing {
                let left = true
                let rect = CGRect(x: left ? 40 : side - 40 - 150, y: y, width: 150, height: 84)
                UIColor(white: 0.17, alpha: 1).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 42).fill()
                UIColor(white: 0.55, alpha: 1).setFill()
                for d in 0..<3 {
                    UIBezierPath(ovalIn: CGRect(x: rect.minX + 38 + CGFloat(d) * 28, y: rect.midY - 7, width: 14, height: 14)).fill()
                }
            }
        }
    }
}

/// The settings switch for ``LockMessages``.
struct LockMessagesToggle: View {
    @AppStorage(LockMessages.key) private var on = false
    var body: some View {
        SettingsToggleRow(symbol: "message.fill", title: "Messages lock screen",
                          subtitle: "Draws the lyrics as a text conversation on the lock screen. Replaces the lock screen cover and animated cover while on.",
                          isOn: $on)
    }
}
