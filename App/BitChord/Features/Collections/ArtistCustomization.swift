import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The short video and the logo a person picked for an artist's page, kept on this device only.
/// The video plays muted and looping over the artist's photo; the logo (a transparent PNG works
/// best) stands in for the name under it.
@MainActor @Observable
final class ArtistCustomization {
    static let shared = ArtistCustomization()

    /// Bumped on every change so a page that read a file earlier reads it again.
    private(set) var revision = 0
    @ObservationIgnored private let folder: URL

    private init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        folder = base.appendingPathComponent("ArtistMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func stem(_ artistID: String) -> String {
        let safe = artistID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" ? Character($0) : "_" }
        return String(safe)
    }

    private func videoFile(_ artistID: String) -> URL { folder.appendingPathComponent(stem(artistID) + ".mp4") }
    private func logoFile(_ artistID: String) -> URL { folder.appendingPathComponent(stem(artistID) + "-logo.png") }

    func layout(for artistID: String) -> ArtistLayout {
        _ = revision
        let key = "artistLayout.\(stem(artistID))"
        let data = UserDefaults.standard.data(forKey: key) ?? Self.shippedLayouts[key]
        guard let data, let layout = try? JSONDecoder().decode(ArtistLayout.self, from: data) else { return ArtistLayout() }
        return layout
    }

    func setLayout(_ layout: ArtistLayout, for artistID: String) {
        guard let data = try? JSONEncoder().encode(layout) else { return }
        UserDefaults.standard.set(data, forKey: "artistLayout.\(stem(artistID))")
        revision += 1
    }

    func videoURL(for artistID: String) -> URL? {
        _ = revision
        let file = videoFile(artistID)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        return Bundle.main.url(forResource: stem(artistID), withExtension: "mp4")
    }

    func logo(for artistID: String) -> UIImage? {
        _ = revision
        if let own = UIImage(contentsOfFile: logoFile(artistID).path) { return own }
        return Bundle.main.url(forResource: stem(artistID) + "-logo", withExtension: "png")
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }

    /// Layouts that ship inside the app (`artist-defaults-layouts.json`, the `layouts.json` of a
    /// backup), used for an artist whose layout this device has never changed.
    private static let shippedLayouts: [String: Data] = {
        guard let url = Bundle.main.url(forResource: "artist-defaults-layouts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let layouts = try? JSONDecoder().decode([String: Data].self, from: data) else { return [:] }
        return layouts
    }()

    /// Copies the picked clip in. Any container the phone records (MOV, MP4) plays from this file.
    func setVideo(from source: URL, for artistID: String) async throws {
        let destination = videoFile(artistID)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
        removeFrames(for: artistID)
        await makeFrame(for: artistID)
        revision += 1
    }

    /// A frame of the clip, so the page's colours can be taken from it instead of the photo.
    /// Also fills in for a clip picked before frames were kept.
    func makeFrame(for artistID: String) async {
        guard let destination = videoURL(for: artistID) else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: destination))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
        let seconds = 0.5
        if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)),
           let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.8) {
            // A new name each time, so the palette cache never hands back the last clip's colours.
            let frame = folder.appendingPathComponent("\(stem(artistID))-frame-\(UUID().uuidString).jpg")
            try? jpeg.write(to: frame, options: .atomic)
            revision += 1
        }
    }

    /// A still from the picked clip, as a file address the artwork palette can read.
    func videoFrame(for artistID: String) -> String? {
        _ = revision
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.lastPathComponent.hasPrefix(stem(artistID) + "-frame-") }?.absoluteString
    }

    private func removeFrames(for artistID: String) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(stem(artistID) + "-frame-") {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Stores the image as a PNG, which keeps its transparency.
    func setLogo(_ image: UIImage, for artistID: String) {
        guard let data = image.pngData() else { return }
        try? data.write(to: logoFile(artistID), options: .atomic)
        revision += 1
    }

    func removeVideo(for artistID: String) {
        try? FileManager.default.removeItem(at: videoFile(artistID))
        removeFrames(for: artistID)
        revision += 1
    }

    func removeLogo(for artistID: String) {
        try? FileManager.default.removeItem(at: logoFile(artistID))
        revision += 1
    }
}

/// How a picked video and logo sit on one artist's page.
struct ArtistLayout: Codable, Equatable {
    /// 1 is the photo's size; more zooms in.
    var videoZoom = 1.0
    /// -1 to 1 across what the zoom leaves to pan over.
    var videoX = 0.0
    var videoY = 0.0
    /// 1 is the default logo height; more is bigger.
    var logoScale = 1.0
    /// -1 to 1, up to down.
    var logoY = 0.0
}

/// A video picked from the photo library, copied to a temporary file the app owns.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("picked-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// A muted, looping video that fills its frame.
struct LoopingVideoView: UIViewRepresentable {
    let url: URL
    var playing = true

    func makeUIView(context: Context) -> LoopingVideoUIView { LoopingVideoUIView() }

    func updateUIView(_ view: LoopingVideoUIView, context: Context) {
        view.mount(url)
        view.setPlaying(playing)
    }

    static func dismantleUIView(_ view: LoopingVideoUIView, coordinator: ()) { view.tearDown() }
}

final class LoopingVideoUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var mounted: URL?

    func mount(_ url: URL) {
        guard url != mounted else { return }
        tearDown()
        mounted = url
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        playerLayer.player = queue
        playerLayer.videoGravity = .resizeAspectFill
        player = queue
    }

    func setPlaying(_ playing: Bool) {
        if playing { player?.play() } else { player?.pause() }
    }

    func tearDown() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        playerLayer.player = nil
        player = nil
        mounted = nil
    }
}

// MARK: - Backup

/// The artist videos, logos and their adjustments as one folder, so they survive deleting the app.
struct ArtistBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.folder] }
    var wrapper: FileWrapper

    init(wrapper: FileWrapper) { self.wrapper = wrapper }
    init(configuration: ReadConfiguration) throws { wrapper = configuration.file }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { wrapper }
}

extension ArtistCustomization {
    private var mediaFolder: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ArtistMedia", isDirectory: true)
    }

    /// How many artists have a video or a logo.
    var backupCount: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: mediaFolder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "mp4" || $0.lastPathComponent.hasSuffix("-logo.png") }.count
    }

    func makeBackup() throws -> FileWrapper {
        var children: [String: FileWrapper] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: mediaFolder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "mp4" || file.lastPathComponent.hasSuffix("-logo.png") {
            children[file.lastPathComponent] = try FileWrapper(url: file, options: .immediate)
        }
        var layouts: [String: Data] = [:]
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("artistLayout.") {
            if let data = value as? Data { layouts[key] = data }
        }
        children["layouts.json"] = FileWrapper(regularFileWithContents: try JSONEncoder().encode(layouts))
        return FileWrapper(directoryWithFileWrappers: children)
    }

    /// Copies everything in a backup folder back in. Returns how many videos and logos came back.
    @discardableResult
    func restore(from folder: URL) async throws -> Int {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        try? FileManager.default.createDirectory(at: mediaFolder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var restored = 0
        var videos: [String] = []
        for file in files {
            let name = file.lastPathComponent
            if name == "layouts.json" {
                if let data = try? Data(contentsOf: file),
                   let layouts = try? JSONDecoder().decode([String: Data].self, from: data) {
                    for (key, value) in layouts { UserDefaults.standard.set(value, forKey: key) }
                }
                continue
            }
            guard file.pathExtension == "mp4" || name.hasSuffix("-logo.png") else { continue }
            let destination = mediaFolder.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: file, to: destination)
            restored += 1
            if file.pathExtension == "mp4" { videos.append(String(name.dropLast(4))) }
        }
        for stem in videos { await makeFrame(for: stem) }
        revision += 1
        return restored
    }
}
