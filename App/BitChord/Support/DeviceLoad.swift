import Foundation

/// Whether the phone is asking apps to ease off: Low Power Mode, or a hot enough device. The
/// decorative, always-moving parts (player shaders, the animated cover behind lyrics) stand down
/// while this holds, so the phone cools instead of being pushed further.
enum DeviceLoad {
    static var constrained: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    /// Already a little warm (or constrained). The costly-but-nice effects, like per-line blur, stand
    /// down at this point rather than waiting for the phone to be hot enough to throttle.
    static var warm: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.fair.rawValue
    }
}
