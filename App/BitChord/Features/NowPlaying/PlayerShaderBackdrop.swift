import AudioDSP
import ShaderPort
import SwiftUI
import UIKit

/// A Metal shader (from Settings → Shaders) drawn over the player's backdrop.
struct PlayerShaderBackdrop: UIViewRepresentable {
    let shaderID: String
    var artwork: UIImage?
    var trackID: String?
    var isPlaying: Bool
    var position: Double
    var duration: Double
    var accent: Color?

    func makeUIView(context: Context) -> CloverShaderView {
        AudioLevels.acquire()
        let view = CloverShaderView(frame: .zero)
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
        view.position = position
        view.duration = duration
        let color = accent.map(UIColor.init)
        view.accent = color
        view.color0 = color
        view.color1 = color
        view.color2 = color
    }
}

/// Shaders that draw the cover into their own scene (record label, planet, sphere...) take the cover
/// card's place; the rest (beams, rain, ocean) keep the card on top. Imported shaders keep it.
enum ShaderCoverPolicy {
    private static let keepsCard: Set<String> = ["builtin:beams", "builtin:rain", "builtin:aqua"]

    static func hidesCard(shaderID: String) -> Bool {
        shaderID.hasPrefix("builtin:") && !keepsCard.contains(shaderID)
    }
}
