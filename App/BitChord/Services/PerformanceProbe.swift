import BitChordCore
import Foundation
import QuartzCore
import UIKit

/// Measures what the screen is actually getting: frames a second, frames that ran late, and the
/// phone's heat (thermal state and Low Power Mode). Every few seconds it writes one line to the
/// diagnostic log, so a session's numbers can be shared from Settings with the rest of the log.
/// It runs only while the diagnostic log is kept and the app is in front, and it is a read-only
/// observer: it draws nothing and keeps nothing in memory.
@MainActor
final class PerformanceProbe {
    static let shared = PerformanceProbe()

    nonisolated static let enabledKey = "performanceLog"

    private var link: CADisplayLink?
    private var windowStart: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var frames = 0
    private var late = 0
    private let window: CFTimeInterval = 5

    /// Starts or stops the probe to match the Advanced switch, the diagnostic log and the app's state.
    func apply(keepLog: Bool, active: Bool) {
        if keepLog && active && UserDefaults.standard.bool(forKey: Self.enabledKey) {
            start()
        } else {
            stop()
        }
    }

    /// Writes a marker line (what just happened) into the log while the probe runs, so a stretch of
    /// late frames can be read against the screen change that came just before it.
    func mark(_ text: String) {
        guard link != nil else { return }
        DiagnosticLog.shared.record(.info, category: "perf", track: nil, message: "mark \(text)")
    }

    private func start() {
        guard link == nil else { return }
        let made = CADisplayLink(target: ProbeTarget(self), selector: #selector(ProbeTarget.fire(_:)))
        made.add(to: .main, forMode: .common)
        link = made
        windowStart = CACurrentMediaTime()
        lastFrame = windowStart
        frames = 0
        late = 0
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    fileprivate func frame(_ now: CFTimeInterval) {
        let gap = now - lastFrame
        lastFrame = now
        frames += 1
        // Anything over 1.5 frames at 60 Hz (25 ms) was a frame the screen could not show on time.
        if gap > 0.025 { late += 1 }
        let elapsed = now - windowStart
        guard elapsed >= window else { return }
        let fps = Double(frames) / elapsed
        let process = ProcessInfo.processInfo
        let heat = switch process.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        let line = String(format: "fps %.1f late %d thermal %@ lowPower %@", fps, late, heat,
                          process.isLowPowerModeEnabled ? "on" : "off")
        DiagnosticLog.shared.record(.info, category: "perf", track: nil, message: line)
        windowStart = now
        frames = 0
        late = 0
    }
}

/// Advanced > Performance log: records the probe's lines into the diagnostic log.
struct PerformanceLogRow: View {
    @AppStorage(PerformanceProbe.enabledKey) private var on = false
    @Environment(AppSettings.self) private var settings

    var body: some View {
        SettingsToggleRow(symbol: "gauge.with.dots.needle.33percent", title: "Performance log",
                          subtitle: "Writes frame rate, late frames and heat to the diagnostic log every few seconds while the app is open. Needs the diagnostic log on.",
                          isOn: Binding(
                              get: { on },
                              set: { value in
                                  on = value
                                  PerformanceProbe.shared.apply(keepLog: settings.keepDiagnosticLog && value, active: true)
                              }))
    }
}

/// CADisplayLink keeps its target, so the probe reaches the main actor through this weak box.
private final class ProbeTarget: NSObject {
    private weak var owner: PerformanceProbe?

    init(_ owner: PerformanceProbe) {
        self.owner = owner
    }

    @objc func fire(_ link: CADisplayLink) {
        let now = link.timestamp
        MainActor.assumeIsolated { owner?.frame(now) }
    }
}
