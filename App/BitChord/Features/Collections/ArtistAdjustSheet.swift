import SwiftUI

/// Sliders for the video and logo picked for an artist's page. The page behind changes as they move.
struct ArtistAdjustSheet: View {
    let artistID: String
    let target: Target

    enum Target: String, Identifiable {
        case video, logo
        var id: String { rawValue }
    }

    @State private var custom = ArtistCustomization.shared
    @Environment(\.dismiss) private var dismiss

    private var layout: Binding<ArtistLayout> {
        Binding(get: { custom.layout(for: artistID) }, set: { custom.setLayout($0, for: artistID) })
    }

    var body: some View {
        NavigationStack {
            Form {
                if target == .video {
                    Section("Video") {
                        slider("Zoom", value: layout.videoZoom, range: 1...3)
                        slider("Left / right", value: layout.videoX, range: -1...1)
                        slider("Up / down", value: layout.videoY, range: -1...1)
                    }
                }
                if target == .logo {
                    Section("Logo") {
                        slider("Size", value: layout.logoScale, range: 0.4...2.5)
                        slider("Up / down", value: layout.logoY, range: -1...1)
                    }
                }
                Section {
                    Button("Reset", role: .destructive) { custom.setLayout(ArtistLayout(), for: artistID) }
                }
            }
            .navigationTitle(target == .video ? "Resize the video" : "Resize the logo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(SonaFont.text(.subheadline)).foregroundStyle(.secondary)
            Slider(value: value, in: range)
        }
    }
}
