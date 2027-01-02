import Foundation
import MediaAccessibility
import SwiftUI

/// Music haptics through iOS's own Music Haptics (Settings > Accessibility > Music Haptics).
///
/// The app doesn't drive the motor. For a song whose recording code (ISRC) it knows, the now playing
/// info names it, and iOS plays Apple's haptic track for that recording. Songs without one stay silent.
/// Needs iOS 18 or later; on older iOS the feature is off.
@MainActor
final class MusicHaptics: ObservableObject {
    static let shared = MusicHaptics()
    nonisolated static let enabledKey = "musicHaptics"

    static var supported: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }

    /// Whether iOS's own Music Haptics is on (Settings > Accessibility).
    @Published private(set) var systemOn = false

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey) }
    }

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        refresh()
        if #available(iOS 18.0, *) {
            // Posted from other threads, so deliver on nil and hop to main (see AGENTS.md).
            for name in [MAMusicHapticsManager.activeStatusDidChangeNotification,
                         MAMusicHaptics.enabledStatusDidChangeNotification] {
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
                }
            }
        }
    }

    private func refresh() {
        if #available(iOS 18.0, *) {
            systemOn = MAMusicHapticsManager.shared.isActive
        }
    }
}

struct MusicHapticsRow: View {
    @ObservedObject private var haptics = MusicHaptics.shared

    var body: some View {
        SettingsToggleRow(
            symbol: "waveform", title: "Music haptics",
            subtitle: !MusicHaptics.supported
                ? "Needs iOS 18 or later."
                : haptics.systemOn
                    ? "Feel the songs that have Apple's haptics. Follows Settings > Accessibility > Music Haptics."
                    : "Turn on Settings > Accessibility > Music Haptics to use this.",
            titleLineLimit: 2, enabled: MusicHaptics.supported, isOn: $haptics.enabled)
    }
}
