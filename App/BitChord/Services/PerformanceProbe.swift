import BitChordCore
import Foundation
import Playback
import QuartzCore
import SwiftUI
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
    /// The app's own CPU time at the start of the window (user plus system), to turn into a share.
    private var cpuAtStart: Double = 0
    private var observers: [NSObjectProtocol] = []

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
        cpuAtStart = Self.cpuSeconds()
        if observers.isEmpty {
            // Heat changes are logged the moment they happen, not at the next window.
            observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    PerformanceProbe.shared.mark("thermal \(Self.heatName(ProcessInfo.processInfo.thermalState))")
                }
            })
            UIDevice.current.isBatteryMonitoringEnabled = true
            observers.append(NotificationCenter.default.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    PerformanceProbe.shared.mark("battery \(Int(UIDevice.current.batteryLevel * 100))%")
                }
            })
        }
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
        let cpuNow = Self.cpuSeconds()
        let cpu = (cpuNow - cpuAtStart) / elapsed * 100
        cpuAtStart = cpuNow
        let line = String(format: "fps %.1f late %d cpu %.0f%% memory %.0fMB thermal %@ lowPower %@ battery %d%%",
                          fps, late, cpu, Self.memoryMB(), Self.heatName(process.thermalState),
                          process.isLowPowerModeEnabled ? "on" : "off",
                          Int(UIDevice.current.batteryLevel * 100))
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

extension PerformanceProbe {
    /// The app's CPU time so far, user plus system, in seconds.
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return user + system
    }

    /// The app's resident memory in megabytes.
    static func memoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.resident_size) / 1_048_576
    }

    static func heatName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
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
