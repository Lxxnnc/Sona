import SwiftUI

/// The app's accent colour. nil is the original monochrome look. Applied with `.tint` at the root, so
/// everything that draws `Color.accentColor` follows it at once, with no restart.
@MainActor
@Observable
final class AppAccent {
    static let shared = AppAccent()

    struct Preset: Identifiable {
        let name: String
        let hex: UInt32
        var id: UInt32 { hex }
        var color: Color { AppAccent.color(hex: hex) }
    }

    static let presets: [Preset] = [
        Preset(name: "Red", hex: 0xFA2D48), Preset(name: "Orange", hex: 0xFF9500),
        Preset(name: "Yellow", hex: 0xFFCC00), Preset(name: "Green", hex: 0x30D158),
        Preset(name: "Mint", hex: 0x63E6BE), Preset(name: "Blue", hex: 0x0A84FF),
        Preset(name: "Indigo", hex: 0x5E5CE6), Preset(name: "Purple", hex: 0xBF5AF2),
        Preset(name: "Pink", hex: 0xFF5FA2),
    ]

    private static let key = "appAccentHex"

    /// The chosen colour as 0xRRGGBB, or nil for the default.
    private(set) var hex: UInt32? = {
        let v = UserDefaults.standard.object(forKey: key) as? Int
        return v.map { UInt32(truncatingIfNeeded: $0) }
    }()

    var color: Color? { hex.map(Self.color(hex:)) }

    func select(hex: UInt32?) {
        self.hex = hex
        if let hex { UserDefaults.standard.set(Int(hex), forKey: Self.key) }
        else { UserDefaults.standard.removeObject(forKey: Self.key) }
    }

    func select(color: Color) {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let v = (UInt32(max(0, min(1, r)) * 255) << 16) | (UInt32(max(0, min(1, g)) * 255) << 8) | UInt32(max(0, min(1, b)) * 255)
        select(hex: v)
    }

    nonisolated static func color(hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
