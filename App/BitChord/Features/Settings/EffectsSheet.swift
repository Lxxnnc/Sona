import SwiftUI

/// Sound effects for everything that plays: a few presets and a slider for each effect.
struct EffectsSheet: View {
    @ObservedObject private var fx = EffectsRuntime.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(EffectsRuntime.presets) { preset in
                                Button(preset.name) { fx.apply(preset) }
                                    .font(SonaFont.text(.subheadline, weight: .semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(fx.isCurrent(preset) ? Color.white : Color.white.opacity(0.14), in: Capsule())
                                    .foregroundStyle(fx.isCurrent(preset) ? Color.black : Color.white)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                Section("Tone") {
                    slider("Bass boost", value: $fx.bass, range: 0...12, text: "\(Int(fx.bass.rounded())) dB")
                    slider("Warmth", value: $fx.warmth, range: 0...1, text: percent(fx.warmth))
                }
                Section("Space") {
                    slider("Stereo width", value: $fx.width, range: 0.5...2, text: percent(fx.width))
                    slider("Reverb", value: $fx.reverb, range: 0...1, text: percent(fx.reverb))
                    slider("Room size", value: $fx.room, range: 0...1, text: percent(fx.room))
                }
                Section {
                    Text("Effects change the sound, so the audio pipeline shows it as altered. They apply to everything you play and last until you set them back to Off.")
                        .font(SonaFont.text(.footnote)).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Audio effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func percent(_ value: Float) -> String { "\(Int((value * 100).rounded()))%" }

    private func slider(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).foregroundStyle(.secondary).monospacedDigit()
            }
            .font(SonaFont.text(.subheadline))
            Slider(value: value, in: range)
        }
    }
}
