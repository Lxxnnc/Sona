import AudioToolbox
import CoreMotion
import Foundation
import SwiftUI

/// What a head gesture does.
enum HeadGestureAction: String, CaseIterable, Identifiable {
    case none, playPause, next, previous, like, forward15, back15, shuffle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "Nothing"
        case .playPause: return "Pause / resume"
        case .next: return "Next track"
        case .previous: return "Previous track"
        case .like: return "Like"
        case .forward15: return "Forward 15 s"
        case .back15: return "Back 15 s"
        case .shuffle: return "Toggle shuffle"
        }
    }
}

enum HeadGesture: String {
    case nod, shake

    var title: String { self == .nod ? "Nod twice" : "Shake your head" }
}

/// Nod twice or shake your head, wearing AirPods Pro, AirPods Max or AirPods (3rd generation and later),
/// to run a player action. The earbuds report how the head turns through Core Motion; a gesture is a
/// run of quick back-and-forth swings on one axis while the other stays quiet.
@MainActor
final class AirPodsGestures: NSObject, ObservableObject, CMHeadphoneMotionManagerDelegate {
    static let shared = AirPodsGestures()

    nonisolated static let enabledKey = "airpodsGestures"
    nonisolated static let nodKey = "airpodsNodAction"
    nonisolated static let shakeKey = "airpodsShakeAction"
    nonisolated static let sensitivityKey = "airpodsSensitivity"
    nonisolated static let chimeKey = "airpodsChime"

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Self.enabledKey); reconcile() } }
    @Published var nodAction: HeadGestureAction { didSet { defaults.set(nodAction.rawValue, forKey: Self.nodKey) } }
    @Published var shakeAction: HeadGestureAction { didSet { defaults.set(shakeAction.rawValue, forKey: Self.shakeKey) } }
    /// 0 (needs a firm gesture) to 1 (a light one).
    @Published var sensitivity: Double {
        didSet {
            defaults.set(sensitivity, forKey: Self.sensitivityKey)
            detector.setSensitivity(sensitivity)
        }
    }
    @Published var chime: Bool { didSet { defaults.set(chime, forKey: Self.chimeKey) } }

    /// The last gesture seen, for the test area on the settings sheet.
    @Published private(set) var lastGesture: HeadGesture?
    @Published private(set) var lastGestureAt = Date.distantPast
    @Published private(set) var connected = false

    /// Set while the settings sheet is open so the test works with nothing playing.
    var testing = false { didSet { reconcile() } }

    static var supported: Bool { CMHeadphoneMotionManager().isDeviceMotionAvailable }

    private let defaults = UserDefaults.standard
    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private let detector = HeadGestureDetector()
    private weak var app: AppModel?
    private var timer: Timer?
    private var running = false

    private override init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: Self.enabledKey)
        nodAction = defaults.string(forKey: Self.nodKey).flatMap(HeadGestureAction.init) ?? .like
        shakeAction = defaults.string(forKey: Self.shakeKey).flatMap(HeadGestureAction.init) ?? .next
        sensitivity = defaults.object(forKey: Self.sensitivityKey) as? Double ?? 0.5
        chime = defaults.object(forKey: Self.chimeKey) as? Bool ?? true
        super.init()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        manager.delegate = self
        detector.setSensitivity(sensitivity)
    }

    func follow(app: AppModel) {
        self.app = app
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
        reconcile()
    }

    /// Motion runs while gestures are on and either something is playing or the settings sheet is open.
    private func reconcile() {
        let playing = app?.player.isPlaying ?? false
        let shouldRun = enabled && Self.supported && (playing || testing)
        if shouldRun, !running {
            running = true
            detector.reset()
            let handler = makeMotionHandler(detector: detector) { [weak self] gesture in
                Task { @MainActor in self?.fire(gesture) }
            }
            manager.startDeviceMotionUpdates(to: queue, withHandler: handler)
        } else if !shouldRun, running {
            running = false
            manager.stopDeviceMotionUpdates()
            connected = false
        }
    }

    private func fire(_ gesture: HeadGesture) {
        lastGesture = gesture
        lastGestureAt = Date()
        let action = gesture == .nod ? nodAction : shakeAction
        guard action != .none, let player = app?.player, enabled else { return }
        if chime { AudioServicesPlaySystemSound(1057) }
        switch action {
        case .none: break
        case .playPause: player.togglePlayPause()
        case .next: player.next()
        case .previous: player.previous()
        case .like: player.toggleLike()
        case .forward15: player.seek(to: player.position + 15)
        case .back15: player.seek(to: max(player.position - 15, 0))
        case .shuffle: player.toggleShuffle()
        }
    }

    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in self.connected = true }
    }

    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in self.connected = false }
    }
}

/// Built outside the main actor: Core Motion calls it on its own queue.
private func makeMotionHandler(detector: HeadGestureDetector, onGesture: @escaping @Sendable (HeadGesture) -> Void) -> CMDeviceMotionHandler {
    { motion, _ in
        guard let motion else { return }
        let rate = motion.rotationRate
        if let gesture = detector.feed(pitchRate: rate.x, yawRate: rate.z, at: motion.timestamp) {
            onGesture(gesture)
        }
    }
}

/// Finds nods and shakes in the head's turning rate (rad/s). Lives on the motion queue.
final class HeadGestureDetector: @unchecked Sendable {
    private struct Swing { var time: Double; var sign: Double; var peak: Double }

    private let lock = NSLock()
    private var threshold = 1.1
    private var nod: [Swing] = []
    private var shake: [Swing] = []
    private var quietUntil = 0.0
    private var recentPitch = 0.0
    private var recentYaw = 0.0

    func setSensitivity(_ value: Double) {
        lock.lock(); defer { lock.unlock() }
        // 1.8 rad/s asks for a firm gesture, 0.6 for a light one.
        threshold = 1.8 - 1.2 * min(max(value, 0), 1)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        nod.removeAll(); shake.removeAll(); recentPitch = 0; recentYaw = 0
    }

    /// Four alternating swings inside 1.4 s on one axis, with the other axis at most half as strong.
    func feed(pitchRate: Double, yawRate: Double, at time: Double) -> HeadGesture? {
        lock.lock(); defer { lock.unlock() }
        guard time >= quietUntil else { return nil }
        recentPitch = max(abs(pitchRate), recentPitch * 0.98)
        recentYaw = max(abs(yawRate), recentYaw * 0.98)
        record(&nod, rate: pitchRate, time: time)
        record(&shake, rate: yawRate, time: time)
        if nod.count >= 4, recentYaw < recentPitch * 0.5 {
            quietUntil = time + 1.6; nod.removeAll(); shake.removeAll()
            return .nod
        }
        if shake.count >= 4, recentPitch < recentYaw * 0.5 {
            quietUntil = time + 1.6; nod.removeAll(); shake.removeAll()
            return .shake
        }
        return nil
    }

    private func record(_ swings: inout [Swing], rate: Double, time: Double) {
        swings.removeAll { time - $0.time > 1.4 }
        guard abs(rate) > threshold else {
            return
        }
        let sign: Double = rate > 0 ? 1 : -1
        if var last = swings.last, last.sign == sign {
            last.peak = max(last.peak, abs(rate))
            swings[swings.count - 1] = last
        } else if let last = swings.last, time - last.time < 0.1 {
            return
        } else {
            swings.append(Swing(time: time, sign: sign, peak: abs(rate)))
        }
    }
}
