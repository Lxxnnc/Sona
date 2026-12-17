import SwiftUI
import UniformTypeIdentifiers

/// Settings: save the artist videos, logos and how they are adjusted to a folder, and bring them back.
struct ArtistBackupRow: View {
    @State private var exporting = false
    @State private var importing = false
    @State private var document: ArtistBackupDocument?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Artist videos and logos backup", systemImage: "externaldrive.badge.icloud")
            Text("Saves every artist video, logo and its size and position to a folder in Files. Restore it after reinstalling the app and it all comes back as you set it.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Back up…") {
                    do {
                        document = ArtistBackupDocument(wrapper: try ArtistCustomization.shared.makeBackup())
                        exporting = true
                    } catch { message = "Couldn't make the backup." }
                }
                .buttonStyle(.bordered)
                Button("Restore…") { importing = true }
                    .buttonStyle(.bordered)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .folder, defaultFilename: "Sona artist media") { result in
            if case .success = result { message = "Saved." } else if case .failure = result { message = "Couldn't save it." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do {
                    let count = try await ArtistCustomization.shared.restore(from: url)
                    message = count == 0 ? "That folder has no artist videos or logos." : "Restored \(count) files."
                } catch { message = "Couldn't restore from that folder." }
            }
        }
    }
}
