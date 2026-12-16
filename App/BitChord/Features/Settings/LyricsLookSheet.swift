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
                && abs(preset.values.wave - look.wave) < 0.01 && (preset.values.color ?? 0) == (look.color ?? 0)
                && abs((preset.values.halo ?? 0) - (look.halo ?? 0)) < 0.01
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
                Section("Colour") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Array(LyricsLook.palettes.enumerated()), id: \.offset) { index, palette in
                                Button { look.color = index; save() } label: {
                                    Circle().fill(swatch(palette))
                                        .frame(width: 34, height: 34)
                                        .overlay(Circle().strokeBorder(Color.white, lineWidth: (look.color ?? 0) == index ? 3 : 0))
                                        .shadow(color: Color(uiColor: palette.from).opacity(0.8), radius: 6)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(palette.name)
                            }
                        }
                        .padding(.vertical, 6).padding(.horizontal, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                Section {
                    slider("Text size", $look.size, LyricsLookValues.ranges.size, "\(Int(look.size)) pt")
                    slider("Line spacing", $look.spacing, LyricsLookValues.ranges.spacing, "\(Int(look.spacing)) pt")
                    slider("Blur", $look.blur, LyricsLookValues.ranges.blur, percent(look.blur))
                    slider("Glow", $look.glow, LyricsLookValues.ranges.glow, percent(look.glow))
                    slider("Wave", $look.wave, LyricsLookValues.ranges.wave, percent(look.wave))
                    slider("Glow aura", Binding(get: { look.halo ?? 0 }, set: { look.halo = $0 }), LyricsLookValues.ranges.halo, percent(look.halo ?? 0))
                } footer: {
                    Text("Blur is how much the lines away from the one being sung soften. Glow and Wave are how strongly a held word glows and its letters rise. 100% is the app's own look; go past it for more. Glow aura is a steady halo around the line being sung. A new colour reaches lines the next time the page opens or the song changes.")
                }
            }
            .navigationTitle("Lyrics style")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func swatch(_ palette: (name: String, from: UIColor, to: UIColor, rainbow: Bool)) -> AnyShapeStyle {
        if palette.rainbow {
            return AnyShapeStyle(AngularGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.55, brightness: 1) }, center: .center))
        }
        return AnyShapeStyle(LinearGradient(colors: [Color(uiColor: palette.from), Color(uiColor: palette.to)], startPoint: .leading, endPoint: .trailing))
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
            .foregroundStyle(Color(uiColor: LyricsLook.palettes[min(look.color ?? 0, LyricsLook.palettes.count - 1)].from))
            .shadow(color: Color(uiColor: LyricsLook.palettes[min(look.color ?? 0, LyricsLook.palettes.count - 1)].from).opacity(sung ? min(1, 0.4 * look.glow) : 0), radius: 8 + 6 * (look.halo ?? 0))
            .offset(y: sung ? -2 * min(look.wave, 3) : 0)
    }
}
