import Foundation

/// Whether the phone is asking apps to ease off: Low Power Mode, or a hot enough device. The
/// decorative, always-moving parts (player shaders, the animated cover behind lyrics) stand down
/// while this holds, so the phone cools instead of being pushed further.
enum DeviceLoad {
    static var constrained: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }
}
