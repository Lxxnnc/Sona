import SwiftUI

/// Settings → Lyrics style: a preview, a few presets and a slider for each part of the look.
/// The lyrics page picks it up the next time its lines are set, which is the next song or the next
/// time the page opens.
struct LyricsLookSheet: View {
    @State private var look = LyricsLook.values
    @Environment(\.dismiss) private var dismiss

    private var chosen: Int? {
        LyricsLook.presets.firstIndex { preset in
            abs(preset.values.size - look.size) < 0.01 && abs(preset.values.spacing - look.spacing) < 0.01
                && abs(preset.values.blur - look.blur) < 0.01 && abs(preset.values.glow - look.glow) < 0.01
                && abs(preset.values.wave - look.wave) < 0.01
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { preview.listRowInsets(EdgeInsets()).listRowBackground(Color.black) }
                Section("Presets") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(LyricsLook.presets.enumerated()), id: \.offset) { index, preset in
                                Button(preset.name) { look = preset.values; save() }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(chosen == index ? Color.white : Color.white.opacity(0.14), in: Capsule())
                                    .foregroundStyle(chosen == index ? Color.black : Color.white)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                Section {
                    slider("Text size", $look.size, LyricsLookValues.ranges.size, "\(Int(look.size)) pt")
                    slider("Line spacing", $look.spacing, LyricsLookValues.ranges.spacing, "\(Int(look.spacing)) pt")
                    slider("Blur", $look.blur, LyricsLookValues.ranges.blur, percent(look.blur))
                    slider("Glow", $look.glow, LyricsLookValues.ranges.glow, percent(look.glow))
                    slider("Wave", $look.wave, LyricsLookValues.ranges.wave, percent(look.wave))
                } footer: {
                    Text("Blur is how much the lines away from the one being sung soften. Glow and Wave are how strongly a held word glows and its letters rise. 100% is the app's own look.")
                }
            }
            .navigationTitle("Lyrics style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func save() { LyricsLook.shared.values = look }
    private func percent(_ value: Double) -> String { value <= 0 ? "Off" : "\(Int((value * 100).rounded()))%" }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(title); Spacer(); Text(text).foregroundStyle(.secondary).monospacedDigit() }.font(.subheadline)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; save() }), in: range)
        }
    }

    /// Three lines the way the page sets them: the one sung in full, its neighbours softened.
    private var preview: some View {
        let scale = look.size / 30
        return VStack(alignment: .leading, spacing: look.spacing) {
            line("When the night comes down", sung: false, scale: scale).blur(radius: 3 * look.blur).opacity(0.5)
            line("I'll be right here singing", sung: true, scale: scale)
            line("Louder than the rest", sung: false, scale: scale).blur(radius: 4.5 * look.blur).opacity(0.4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private func line(_ text: String, sung: Bool, scale: Double) -> some View {
        Text(text)
            .font(.system(size: 22 * scale, weight: .heavy))
            .foregroundStyle(.white)
            .shadow(color: .white.opacity(sung ? 0.55 * min(look.glow, 2) / 2 * 2 : 0), radius: 8)
            .offset(y: sung ? -2 * look.wave : 0)
    }
}
