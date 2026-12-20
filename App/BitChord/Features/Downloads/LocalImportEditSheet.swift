import BitChordCore
import Downloads
import PhotosUI
import SwiftUI
import UIKit

/// Shown after files are picked in Files: each one's title, artist, album and cover, filled from its
/// own tags, to change before it joins the library.
struct LocalImportEditSheet: View {
    let urls: [URL]
    let onImport: ([URL: LocalImportEdit]) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var drafts: [URL: Draft] = [:]
    @State private var loaded = false

    struct Draft {
        var title = ""
        var artist = ""
        var album = ""
        var cover: Data?
        var embeddedCover: Data?
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(urls, id: \.self) { url in
                    Section(url.lastPathComponent) {
                        LocalImportEditRow(draft: binding(for: url))
                    }
                }
            }
            .navigationTitle("Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        onImport(edits())
                        dismiss()
                    }
                    .disabled(!loaded)
                }
            }
            .task { await load() }
        }
    }

    private func binding(for url: URL) -> Binding<Draft> {
        Binding(get: { drafts[url] ?? Draft() }, set: { drafts[url] = $0 })
    }

    private func load() async {
        guard !loaded else { return }
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let tags = await EmbeddedTags.read(from: url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            let stem = (url.lastPathComponent as NSString).deletingPathExtension
            drafts[url] = Draft(title: tags.title ?? stem, artist: tags.artist ?? "", album: tags.album ?? "",
                                cover: nil, embeddedCover: tags.artwork)
        }
        loaded = true
    }

    /// The importer ignores blank fields and keeps the file's own tag for them; the fields start filled from those tags.
    private func edits() -> [URL: LocalImportEdit] {
        var result: [URL: LocalImportEdit] = [:]
        for (url, draft) in drafts {
            result[url] = LocalImportEdit(title: draft.title, artist: draft.artist, album: draft.album, cover: draft.cover)
        }
        return result
    }
}

private struct LocalImportEditRow: View {
    @Binding var draft: LocalImportEditSheet.Draft
    @State private var picked: PhotosPickerItem?

    var body: some View {
        HStack(spacing: 14) {
            PhotosPicker(selection: $picked, matching: .images) {
                cover
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(3)
                    }
            }
            .buttonStyle(.plain)
            VStack(spacing: 8) {
                TextField("Title", text: $draft.title)
                TextField("Artist", text: $draft.artist)
                TextField("Album", text: $draft.album)
            }
            .textFieldStyle(.roundedBorder)
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { draft.cover = data }
            }
        }
        if draft.cover != nil {
            Button("Use the file's own cover", role: .destructive) { draft.cover = nil; picked = nil }
                .font(.footnote)
        }
    }

    @ViewBuilder private var cover: some View {
        if let data = draft.cover ?? draft.embeddedCover, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(.quaternary).overlay(Image(systemName: "music.note").foregroundStyle(.secondary))
        }
    }
}
