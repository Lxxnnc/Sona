import AudioDSP
import AVFoundation
import CoreHaptics
import Foundation
import Playback
import SwiftUI

/// Feels the music: the Taptic Engine follows the bass as a soft rumble and taps on each beat.
///
/// Apple's own Music Haptics only plays for Apple Music's catalogue, so this reads the sound as it
/// plays (``AudioLevels``, the same measurements the shaders use) and drives Core Haptics from it.
/// Off by default. It runs only while the sound is flowing, and stands down when the phone is hot.
@MainActor
final class MusicHaptics: ObservableObject {
    static let shared = MusicHaptics()
    nonisolated static let enabledKey = "musicHaptics"
    nonisolated static let strengthKey = "musicHapticsStrength"
    nonisolated static let backgroundKey = "musicHapticsBackground"

    static var supported: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            apply()
        }
    }

    /// 0.2 (faint) to 1 (full).
    /// Names the song to iOS so its own Music Haptics plays Apple's haptic track in the background.
    @Published var inBackground: Bool {
        didSet {
            UserDefaults.standard.set(inBackground, forKey: Self.backgroundKey)
        }
    }

    @Published var strength: Double {
        didSet {
            UserDefaults.standard.set(strength, forKey: Self.strengthKey)
            driver.setStrength(Float(strength))
        }
    }

    private let driver = MusicHapticDriver()

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Self.enabledKey)
        inBackground = defaults.bool(forKey: Self.backgroundKey)
        strength = min(max(defaults.object(forKey: Self.strengthKey) as? Double ?? 0.7, 0.2), 1)
    }

    func bootstrap() { apply() }

    private func apply() {
        if enabled, Self.supported {
            driver.start(strength: Float(strength))
        } else {
            driver.stop()
        }
    }
}

/// All of its state lives on its own queue; the timer, the engine and the players never leave it.
final class MusicHapticDriver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sona.music-haptics", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var running = false
    private var strength: Float = 0.7

    private var engine: CHHapticEngine?
    private var rumble: CHHapticAdvancedPatternPlayer?
    private var rumbleStart: TimeInterval = 0
    private var rumbleLevel: Float = -1
    private var retryAfter: TimeInterval = 0
    private var beatHeld = false
    private var lastBeat: TimeInterval = 0
    private var latency: TimeInterval = 0
    private var latencyChecked: TimeInterval = 0
    /// Whether the timer runs at frame rate. Paused music drops it to once a second.
    private var fast = true

    func start(strength: Float) {
        queue.async { [self] in
            self.strength = strength
            guard !running else { return }
            running = true
            AudioLevels.acquire()
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(4))
            source.setEventHandler { [weak self] in self?.tick() }
            timer = source
            source.resume()
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            running = false
            timer?.cancel()
            timer = nil
            AudioLevels.release()
            tearDown()
        }
    }

    func setStrength(_ value: Float) {
        queue.async { [self] in strength = value }
    }

    // MARK: - Each tick

    private func tick() {
        // While nothing is publishing audio, tick once a second instead of 30 times, so paused music costs little.
        let audible = AudioLevels.shared.secondsSincePublish() < 0.25
        if audible != fast, let timer {
            fast = audible
            timer.schedule(deadline: .now(), repeating: audible ? .milliseconds(33) : .seconds(1), leeway: .milliseconds(audible ? 4 : 100))
        }
        let now = ProcessInfo.processInfo.systemUptime
        // iOS is playing this song's own haptic track (named in the now playing info): don't double it.
        guard NamedHapticRecording.shared.current == nil else {
            quiet()
            return
        }
        // Sound stopped (paused, between tracks) or the phone is too hot: nothing to feel.
        guard AudioLevels.shared.secondsSincePublish() < 0.25, !DeviceLoad.constrained else {
            quiet()
            return
        }
        guard let engine = readyEngine(now) else { return }
        refreshLatency(now)
        let reading = AudioLevels.shared.read()
        let at = engine.currentTime + latency

        // The rumble: bass carries it, the mids add a little body.
        let level = min(1, powf(reading.bass, 1.3) * 0.75 + reading.mid * 0.15)
        let wanted: Float = level < 0.08 ? 0 : level * strength * 0.5
        do {
            if now - rumbleStart > 26 || rumble == nil {
                try startRumble(engine)
                rumbleStart = now
                rumbleLevel = -1
            }
            if abs(wanted - rumbleLevel) > 0.02 {
                let parameter = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: wanted, relativeTime: 0)
                try rumble?.sendParameters([parameter], atTime: at)
                rumbleLevel = wanted
            }

            // A tap on each beat, once, on its rising edge.
            if reading.beat > 0.95, !beatHeld, now - lastBeat > 0.15 {
                beatHeld = true
                lastBeat = now
                let intensity = min(1, strength * (0.55 + 0.45 * reading.bass))
                let tap = CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35 + 0.5 * reading.treble),
                ], relativeTime: 0)
                let player = try engine.makePlayer(with: CHHapticPattern(events: [tap], parameters: []))
                try player.start(atTime: at)
            } else if reading.beat < 0.5 {
                beatHeld = false
            }
        } catch {
            // The engine was reclaimed (backgrounded, audio route change): rebuild shortly.
            tearDown()
            retryAfter = now + 1
        }
    }

    private func quiet() {
        guard rumble != nil, rumbleLevel != 0 else { beatHeld = false; return }
        let parameter = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: 0, relativeTime: 0)
        try? rumble?.sendParameters([parameter], atTime: CHHapticTimeImmediate)
        rumbleLevel = 0
        beatHeld = false
    }

    // MARK: - Engine

    private func readyEngine(_ now: TimeInterval) -> CHHapticEngine? {
        if let engine { return engine }
        guard now >= retryAfter else { return nil }
        do {
            let made = try CHHapticEngine()
            made.isAutoShutdownEnabled = false
            let lost: (CHHapticEngine.StoppedReason) -> Void = { [weak self] _ in
                self?.queue.async { self?.tearDown() }
            }
            made.stoppedHandler = lost
            made.resetHandler = { [weak self] in self?.queue.async { self?.tearDown() } }
            try made.start()
            engine = made
            return made
        } catch {
            retryAfter = now + 2
            return nil
        }
    }

    private func startRumble(_ engine: CHHapticEngine) throws {
        try? rumble?.stop(atTime: CHHapticTimeImmediate)
        let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.25),
        ], relativeTime: 0, duration: 30)
        let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
        let silent = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: 0, relativeTime: 0)
        try player.start(atTime: CHHapticTimeImmediate)
        try player.sendParameters([silent], atTime: CHHapticTimeImmediate)
        rumble = player
    }

    private func tearDown() {
        try? rumble?.stop(atTime: CHHapticTimeImmediate)
        rumble = nil
        rumbleLevel = -1
        engine?.stoppedHandler = { _ in }
        engine?.resetHandler = {}
        engine?.stop(completionHandler: nil)
        engine = nil
        beatHeld = false
    }

    /// Wireless outputs play the sound late; the haptics wait the same time so they land with it.
    private func refreshLatency(_ now: TimeInterval) {
        guard now - latencyChecked > 3 else { return }
        latencyChecked = now
        latency = min(max(AVAudioSession.sharedInstance().outputLatency, 0), 0.4)
    }
}

/// The settings row: a switch and, once it is on, how strong it feels.
struct MusicHapticsRow: View {
    @ObservedObject private var haptics = MusicHaptics.shared

    var body: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(
                symbol: "waveform", title: "Music haptics",
                subtitle: MusicHaptics.supported
                    ? "Feel the bass and the beat as the song plays. Follows System Haptics."
                    : "This iPhone can't play haptics.",
                titleLineLimit: 2, enabled: MusicHaptics.supported, isOn: $haptics.enabled)
            if haptics.enabled {
                SettingsToggleRow(
                    symbol: "moon.zzz", title: "In the background",
                    subtitle: "iOS plays its own haptics for songs that have them, with the screen off. Needs Settings > Accessibility > Music Haptics on.",
                    titleLineLimit: 2, enabled: MusicHaptics.supported, isOn: $haptics.inBackground)
                HStack(spacing: 12) {
                    Image(systemName: "minus").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $haptics.strength, in: 0.2...1)
                    Image(systemName: "plus").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
    }
}
