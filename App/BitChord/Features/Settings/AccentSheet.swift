import SwiftUI

/// Pick the app's accent colour: a preset, your own, or the original monochrome.
struct AccentSheet: View {
    private let accent = AppAccent.shared
    @State private var custom: Color = AppAccent.shared.color ?? .blue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 5), spacing: 14) {
                        swatch(nil, color: Color.primary, name: "Default")
                        ForEach(AppAccent.presets) { preset in
                            swatch(preset.hex, color: preset.color, name: preset.name)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    ColorPicker("Custom colour", selection: $custom, supportsOpacity: false)
                        .onChange(of: custom) { _, new in accent.select(color: new) }
                } footer: {
                    Text("Changes the highlight on the current song, buttons and controls. It applies right away.")
                }
                Section("Preview") {
                    HStack(spacing: 14) {
                        Image(systemName: "play.circle.fill").font(.largeTitle)
                        Text("Now playing").font(.headline)
                        Spacer()
                        Image(systemName: "heart.fill")
                    }
                    .foregroundStyle(Color.accentColor)
                }
            }
            .navigationTitle("Accent colour")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(accent.color)
    }

    private func swatch(_ hex: UInt32?, color: Color, name: String) -> some View {
        let selected = accent.hex == hex
        return Button {
            accent.select(hex: hex)
            if let hex { custom = AppAccent.color(hex: hex) }
        } label: {
            Circle().fill(color)
                .frame(width: 40, height: 40)
                .overlay {
                    if hex == nil { Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1) }
                    if selected { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(hex == nil ? Color(.systemBackground) : .white) }
                }
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.6 : 0), lineWidth: 2).padding(-4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
