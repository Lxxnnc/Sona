import SwiftUI
import UniformTypeIdentifiers

/// The app's font: the system's in a few designs, or a font file of your own.
struct FontSheet: View {
    @State private var choice = AppFont.savedChoice
    @State private var family = AppFont.savedFamily
    @State private var importing = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(AppFont.Choice.allCases.filter { $0 != .imported }) { option in
                        row(option, title: option.title)
                    }
                    if let family { row(.imported, title: family) }
                    Button("Import a font…") { importing = true }
                    if family != nil {
                        Button("Remove \(family ?? "")", role: .destructive) {
                            AppFont.removeImported()
                            family = nil
                            choice = AppFont.savedChoice
                        }
                    }
                } footer: {
                    Text("Pick a .ttf or .otf file from Files. The change shows after you close and reopen the app.")
                }
                if failed {
                    Text("That file isn't a font iOS can read.").foregroundStyle(.red).font(.footnote)
                }
                Section("Preview") {
                    Text("The quick brown fox").font(.title2.bold())
                    Text("Jumps over the lazy dog. 0123456789").font(.subheadline)
                }
                .fontDesign(previewDesign)
            }
            .navigationTitle("Font")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.font, .trueTypeFont, .opentypeFont]) { result in
                guard case .success(let url) = result else { return }
                if let name = AppFont.importFont(from: url) {
                    family = name
                    choice = .imported
                    failed = false
                } else {
                    failed = true
                }
            }
        }
    }

    private var previewDesign: Font.Design? {
        switch choice {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        default: return nil
        }
    }

    private func row(_ option: AppFont.Choice, title: String) -> some View {
        Button {
            choice = option
            AppFont.select(option)
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if choice == option { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
    }
}
