import ShaderPort
import SwiftUI
import UniformTypeIdentifiers

/// Player shaders: import a Workshop JSON package or a .metal file, pick one for the player's
/// backdrop. Ported from Clover (Lxxnnc/Clover). No shaders are included; bring your own.
struct ShadersSheet: View {
    @AppStorage("shaderPlayerID") private var picked = ""
    @AppStorage("shaderLyricsID") private var pickedLyrics = ""
    private let lyricShaders = CloverShaders.lyricShaders()
    @State private var shaders: [[String: String]] = CloverShaders.playerShaders()
    @State private var importing = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row(id: "", name: "Off", problem: nil)
                    ForEach(shaders, id: \.self) { shader in
                        row(id: shader["id"] ?? "", name: shader["name"] ?? "Shader", problem: shader["problem"])
                    }
                    Button("Import a shader…") { importing = true }
                } footer: {
                    Text("Pick a Workshop JSON package or a .metal shader from Files. It draws over the player's background and reacts to the artwork's colours. Shaders are not included.")
                }
                Section {
                    lyricRow(id: "", name: "Off", problem: nil)
                    ForEach(lyricShaders, id: \.self) { shader in
                        lyricRow(id: shader["id"] ?? "", name: (shader["name"] ?? "Shader").replacingOccurrences(of: " (lyrics)", with: ""), problem: shader["problem"])
                    }
                } header: {
                    Text("Lyrics shaders")
                } footer: {
                    Text("Draws the lyrics page as one big line at a time, with an effect on the words. It needs lyrics with timings. Open the lyrics page after picking one.")
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Shaders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
                guard case .success(let url) = result else { return }
                var problem: NSString?
                if let name = CloverShaders.importFile(at: url, problem: &problem) {
                    message = "Imported \(name)."
                    shaders = CloverShaders.playerShaders()
                    if let id = shaders.first(where: { $0["name"] == name })?["id"] { picked = id }
                } else {
                    message = (problem as String?) ?? "That file couldn't be used."
                }
            }
        }
    }

    private static var types: [UTType] {
        [.json, UTType(filenameExtension: "metal") ?? .plainText, .data]
    }

    private func lyricRow(id: String, name: String, problem: String?) -> some View {
        Button { if problem == nil { pickedLyrics = id } } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(problem == nil ? Color.primary : Color.secondary)
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                }
                Spacer()
                if pickedLyrics == id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
    }

    private func row(id: String, name: String, problem: String?) -> some View {
        Button {
            if problem == nil { picked = id }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(problem == nil ? Color.primary : Color.secondary)
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                }
                Spacer()
                if picked == id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .swipeActions {
            if !id.isEmpty, !id.hasPrefix("builtin:") {
                Button("Delete", role: .destructive) {
                    CloverShaders.removeShader(withIdentifier: id)
                    if picked == id { picked = "" }
                    shaders = CloverShaders.playerShaders()
                }
            }
        }
    }
}
