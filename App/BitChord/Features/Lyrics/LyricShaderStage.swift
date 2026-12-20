import AudioDSP
import Lyrics
import ShaderPort
import SwiftUI
import UIKit

/// The lyrics page when a lyrics shader is picked (Settings → Shaders): a Metal view that draws the
/// line being sung, large, with the shader's effect on the words, over the cover's colours.
struct LyricShaderStage: UIViewRepresentable {
    let shaderID: String
    let lines: [LyricLine]
    let clock: LyricFrameClock
    var artwork: UIImage?
    var trackID: String?
    var isPlaying: Bool

    func makeUIView(context: Context) -> CloverShaderView {
        AudioLevels.acquire()
        let view = CloverShaderView(frame: .zero)
        view.backgroundColor = .clear
        view.shaderIdentifier = shaderID
        view.levelProvider = {
            let reading = AudioLevels.shared.read()
            return [reading.bass, reading.mid, reading.treble, reading.beat].map { NSNumber(value: $0) }
        }
        return view
    }

    static func dismantleUIView(_ view: CloverShaderView, coordinator: ()) { AudioLevels.release() }

    func updateUIView(_ view: CloverShaderView, context: Context) {
        view.shaderIdentifier = shaderID
        view.artwork = artwork
        view.trackID = trackID
        view.playing = isPlaying
        let lines = lines
        let clock = clock
        view.lyricProvider = {
            let position = clock.positionMs
            guard let index = lines.lastIndex(where: { $0.timeMs <= position }) else { return "" }
            return lines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Loads the playing song's cover for the stage.
struct LyricShaderPage: View {
    let shaderID: String
    let lines: [LyricLine]
    let clock: LyricFrameClock
    let isPlaying: Bool
    @Environment(PlayerController.self) private var player: PlayerController?
    @State private var art = PlayerArtworkLoader()

    var body: some View {
        let url = PlayerArtworkLoader.url(for: player?.currentSong)
        LyricShaderStage(shaderID: shaderID, lines: lines, clock: clock, artwork: art.image,
                         trackID: player?.currentSong?.videoId, isPlaying: isPlaying)
            .task(id: url) { await art.load(url) }
            .allowsHitTesting(false)
    }
}
