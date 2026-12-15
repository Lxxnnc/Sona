import AudioDSP
import Foundation

/// The listener's sound effects: bass boost, warmth, stereo width and reverb. Remembers them and
/// hands them to the audio chain (``EffectsControl``), which every deck reads.
@MainActor
final class EffectsRuntime: ObservableObject {
    static let shared = EffectsRuntime()

    struct Preset: Identifiable {
        let name: String
        let bass: Float, warmth: Float, reverb: Float, room: Float, width: Float
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: "Off", bass: 0, warmth: 0, reverb: 0, room: 0.5, width: 1),
        Preset(name: "Bass boost", bass: 8, warmth: 0, reverb: 0, room: 0.5, width: 1),
        Preset(name: "Concert hall", bass: 0, warmth: 0, reverb: 0.4, room: 0.85, width: 1.3),
        Preset(name: "Warm analog", bass: 2, warmth: 0.55, reverb: 0, room: 0.5, width: 1),
        Preset(name: "Wide stereo", bass: 0, warmth: 0, reverb: 0, room: 0.5, width: 1.6),
        Preset(name: "Small room", bass: 1, warmth: 0.15, reverb: 0.25, room: 0.2, width: 1.1),
    ]

    private let control = EffectsControl.shared
    private let defaults = UserDefaults.standard

    @Published var bass: Float { didSet { control.bassDb = bass; defaults.set(bass, forKey: "fxBass") } }
    @Published var warmth: Float { didSet { control.warmth = warmth; defaults.set(warmth, forKey: "fxWarmth") } }
    @Published var reverb: Float { didSet { control.reverb = reverb; defaults.set(reverb, forKey: "fxReverb") } }
    @Published var room: Float { didSet { control.room = room; defaults.set(room, forKey: "fxRoom") } }
    @Published var width: Float { didSet { control.width = width; defaults.set(width, forKey: "fxWidth") } }

    private init() {
        let saved = UserDefaults.standard
        func value(_ key: String, _ fallback: Float) -> Float {
            saved.object(forKey: key) == nil ? fallback : saved.float(forKey: key)
        }
        bass = value("fxBass", 0)
        warmth = value("fxWarmth", 0)
        reverb = value("fxReverb", 0)
        room = value("fxRoom", 0.5)
        width = value("fxWidth", 1)
        // didSet does not run inside init, so the chain is told here.
        control.bassDb = bass
        control.warmth = warmth
        control.reverb = reverb
        control.room = room
        control.width = width
    }

    var isOn: Bool { control.isActive }

    func apply(_ preset: Preset) {
        bass = preset.bass
        warmth = preset.warmth
        reverb = preset.reverb
        room = preset.room
        width = preset.width
    }

    func isCurrent(_ preset: Preset) -> Bool {
        abs(bass - preset.bass) < 0.05 && abs(warmth - preset.warmth) < 0.01 && abs(reverb - preset.reverb) < 0.01
            && abs(room - preset.room) < 0.01 && abs(width - preset.width) < 0.01
    }
}
