import AVFoundation
import BitChordCore
import Foundation
import InnerTube
import PlaybackQueue
import SwiftUI

/// A radio host: it builds a queue around a vibe, keeps it topped up, and talks between songs
/// ("Up next, …") with the music turned down underneath. The lines come from templates filled with
/// what is known about the songs, and the voice is the system's own, so it needs no account, key or
/// network of its own.
@MainActor
final class DJRuntime: ObservableObject {
    static let shared = DJRuntime()

    enum Talk: String, CaseIterable, Identifiable {
        case always, often, sometimes
        var id: String { rawValue }
        var title: String {
            switch self {
            case .always: return "Every song"
            case .often: return "Often"
            case .sometimes: return "Now and then"
            }
        }
        /// How many songs go by between two spoken intros.
        var gap: ClosedRange<Int> {
            switch self {
            case .always: return 1...1
            case .often: return 2...3
            case .sometimes: return 4...6
            }
        }
    }

    static let presets = ["Chill", "Workout", "Late night", "Focus", "Throwback", "Party", "Feel good", "Sad hours", "Road trip"]
    private static let seededVibe = "what you're playing"

    @Published private(set) var isActive = false
    @Published private(set) var isSpeaking = false
    @Published private(set) var vibe = ""
    @Published private(set) var isBuilding = false
    @Published var talk: Talk {
        didSet { UserDefaults.standard.set(talk.rawValue, forKey: "djTalk") }
    }
    @Published var voiceID: String {
        didSet { UserDefaults.standard.set(voiceID, forKey: "djVoice") }
    }
    @Published var lastVibe: String {
        didSet { UserDefaults.standard.set(lastVibe, forKey: "djVibe") }
    }

    private weak var app: AppModel?
    private var timer: Timer?
    private let voice = DJVoice()

    private var currentID: String?
    private var previous: Song?
    private var songsSinceTalk = 0
    private var nextGap = 1
    private var started: Date = .distantPast
    private var fetching = false
    private var added: Set<String> = []
    private var lastLine: [String: Int] = [:]
    private var duckTask: Task<Void, Never>?

    private init() {
        let defaults = UserDefaults.standard
        talk = Talk(rawValue: defaults.string(forKey: "djTalk") ?? "") ?? .often
        voiceID = defaults.string(forKey: "djVoice") ?? ""
        lastVibe = defaults.string(forKey: "djVibe") ?? ""
        voice.onFinish = { [weak self] in
            Task { @MainActor in self?.finishedSpeaking() }
        }
    }

    func follow(app: AppModel) {
        self.app = app
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: - Starting and stopping

    /// Builds a queue for `vibe` and starts it. An empty vibe follows the song that is playing now.
    func start(vibe typed: String) async {
        guard let app, !isBuilding else { return }
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let seed = app.player.currentSong
        let seeded = trimmed.isEmpty
        isBuilding = true
        defer { isBuilding = false }
        stopSpeaking()
        added = []
        previous = nil
        currentID = nil
        songsSinceTalk = 0
        nextGap = 1
        lastLine = [:]
        let label = seeded ? Self.seededVibe : trimmed
        if seeded, seed == nil { return notify("Play a song first, or type a vibe.") }

        if seeded, let seed {
            let result = await app.player.startRadio(from: seed)
            guard case .started = result else { return notify("Couldn't start the DJ.") }
            added = Set(app.player.songs.map(\.videoId))
        } else {
            let songs = await fetch(queries: Self.queries(for: label), excluding: [])
            guard !songs.isEmpty else { return notify("Couldn't find songs for \"\(label)\".") }
            added = Set(songs.map(\.videoId))
            app.player.play(songs, source: QueueSource(title: "DJ · \(label)", type: .search))
        }
        vibe = label
        if !seeded { lastVibe = trimmed }
        started = Date()
        isActive = true
    }

    func stop() {
        isActive = false
        stopSpeaking()
        added = []
        currentID = nil
        previous = nil
    }

    /// Plays a sample line in the chosen voice, so the picker can be judged by ear.
    func preview() {
        stopSpeaking()
        voice.speak("Hey, it's your DJ. Here's something you might like, coming up next.", voiceID: voiceID)
    }

    /// The DJ says something about the song that is on now, whenever you ask.
    func speakNow() {
        guard isActive, let song = app?.player.currentSong else { return }
        speak(line(for: song, first: false))
    }

    // MARK: - Following playback

    private func tick() {
        guard isActive, let app else { return }
        guard let song = app.player.currentSong else { return }
        // The queue was replaced by something else (a song picked, an album played): the DJ is done.
        if Date().timeIntervalSince(started) > 6, !app.player.songs.contains(where: { added.contains($0.videoId) }) {
            return stop()
        }
        if song.videoId != currentID {
            let first = currentID == nil
            currentID = song.videoId
            songChanged(to: song, first: first)
            previous = song
        }
        topUp(after: song)
    }

    private func songChanged(to song: Song, first: Bool) {
        guard app?.player.playWhenReady == true else { return }
        songsSinceTalk += 1
        guard first || songsSinceTalk >= nextGap else { return }
        songsSinceTalk = 0
        nextGap = Int.random(in: talk.gap)
        speak(line(for: song, first: first))
    }

    /// Keeps a few songs ahead, from the same vibe and the artist of what just played.
    private func topUp(after song: Song) {
        guard let app, !fetching else { return }
        let ahead = app.player.songs.count - app.player.currentIndex - 1
        guard ahead < 3 else { return }
        fetching = true
        var queries = Self.queries(for: vibe)
        queries.append("\(song.primaryArtist) \(vibe == Self.seededVibe ? "" : vibe)".trimmingCharacters(in: .whitespaces))
        if vibe == Self.seededVibe { queries.append("songs like \(song.title) \(song.primaryArtist)") }
        Task { [weak self] in
            guard let self else { return }
            let known = Set(app.player.songs.map(\.videoId)).union(self.added)
            let songs = await self.fetch(queries: queries, excluding: known)
            self.fetching = false
            guard self.isActive, !songs.isEmpty else { return }
            let batch = Array(songs.prefix(8))
            self.added.formUnion(batch.map(\.videoId))
            _ = app.player.queue.queueSongs(batch, next: false)
        }
    }

    // MARK: - Songs

    private static func queries(for vibe: String) -> [String] {
        guard vibe != seededVibe else { return [] }
        return [vibe, "\(vibe) songs", "best \(vibe) music"]
    }

    private func fetch(queries: [String], excluding: Set<String>) async -> [Song] {
        guard let repository = app?.repository else { return [] }
        var seen = excluding
        var seenTitles: Set<String> = []
        var perArtist: [String: Int] = [:]
        var pool: [Song] = []
        for query in queries where !query.isEmpty {
            guard let rows = try? await repository.search(query: query, filter: .songs) else { continue }
            for song in rows.compactMap(\.song) where !song.isPodcast && !seen.contains(song.videoId) {
                let key = "\(song.title.lowercased())|\(song.primaryArtist.lowercased())"
                guard seenTitles.insert(key).inserted, perArtist[song.primaryArtist, default: 0] < 3 else { continue }
                perArtist[song.primaryArtist, default: 0] += 1
                seen.insert(song.videoId)
                pool.append(song)
            }
        }
        return Array(pool.shuffled().prefix(25))
    }

    private func notify(_ message: String) {
        app?.player.notice = QueueNotice(message: message, symbol: AppSymbol.error)
    }

    // MARK: - Speaking

    private func speak(_ text: String) {
        voice.speak(text, voiceID: voiceID)
        isSpeaking = true
        duck(to: 0.22)
    }

    private func stopSpeaking() {
        voice.stop()
        isSpeaking = false
        duck(to: 1)
    }

    private func finishedSpeaking() {
        isSpeaking = false
        duck(to: 1)
    }

    /// Eases the music's level so the voice doesn't arrive as a jolt.
    private func duck(to target: Float) {
        guard let engine = app?.player.engine else { return }
        duckTask?.cancel()
        let from = engine.duckGain
        duckTask = Task { @MainActor in
            let steps = 12
            for step in 1...steps {
                if Task.isCancelled { return }
                engine.duckGain = from + (target - from) * Float(step) / Float(steps)
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    // MARK: - Lines

    private func line(for song: Song, first: Bool) -> String {
        let title = Self.spoken(song.title)
        let artist = Self.spoken(song.primaryArtist)
        let mood = vibe == Self.seededVibe ? nil : vibe.lowercased()
        var pool: [String] = []
        var key = "mid"
        if first {
            key = "first"
            let part = Self.partOfDay()
            if let mood {
                pool = [
                    "Hey, it's your DJ. Good \(part). I've got a \(mood) set lined up. We're opening with \(title) by \(artist).",
                    "Alright, \(mood) it is. Let's kick things off with \(artist), \(title).",
                    "Welcome in. \(mood.capitalized) vibes, coming right up. First, \(title) by \(artist).",
                ]
            } else {
                pool = [
                    "Hey, it's your DJ. Good \(part). I'll keep this going from what you've been playing. Here's \(title) by \(artist).",
                    "Alright, I've got you. Let's keep the vibe going with \(artist), \(title).",
                ]
            }
        } else {
            pool = [
                "Up next, \(title) by \(artist).",
                "Here's \(artist) with \(title).",
                "\(artist). \(title). Let's go.",
                "Coming up, \(title) from \(artist).",
                "Stay with me. This is \(title) by \(artist).",
            ]
            if let mood {
                pool += [
                    "Keeping the \(mood) going with \(title).",
                    "Another good one for the \(mood) mood. \(title), by \(artist).",
                ]
            }
            if let album = song.albumName, !album.isEmpty, album.lowercased() != song.title.lowercased() {
                pool.append("From the album \(Self.spoken(album)), here's \(title) by \(artist).")
            }
            if let previous {
                let previousArtist = Self.spoken(previous.primaryArtist)
                if previousArtist.lowercased() == artist.lowercased() {
                    key = "same"
                    pool = [
                        "Two in a row from \(artist). Here's \(title).",
                        "More \(artist), because why not. This is \(title).",
                    ]
                } else {
                    pool.append("That was \(Self.spoken(previous.title)) by \(previousArtist). Now, \(title).")
                }
            }
            if Int.random(in: 0..<8) == 0 {
                pool.append("It's \(Self.clock()). Perfect time for \(title) by \(artist).")
            }
        }
        var index = Int.random(in: 0..<pool.count)
        if pool.count > 1, index == lastLine[key] { index = (index + 1) % pool.count }
        lastLine[key] = index
        return pool[index]
    }

    /// A title as it is said aloud: no brackets, "feat." tails or remaster tags.
    static func spoken(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+-\s+.*(remaster|version|edit|mix|live).*$"#, with: "",
                                             options: [.regularExpression, .caseInsensitive])
        result = result.replacingOccurrences(of: #"\s+(feat|ft)\.?\s.*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? text : result
    }

    private static func partOfDay() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<22: return "evening"
        default: return "night"
        }
    }

    private static func clock() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: Date())
    }
}

/// The speech synthesizer, kept away from the main actor so its delegate can be an `NSObject`.
final class DJVoice: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    var onFinish: (() -> Void)?
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, voiceID: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? DJVoices.best
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.96
        utterance.preUtteranceDelay = 0.15
        utterance.postUtteranceDelay = 0.1
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { onFinish?() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { onFinish?() }
}

/// The system's English voices without the novelty and old robotic ones, the most natural first.
enum DJVoices {
    /// Names that read most like a person when spoken in an announcer's tone.
    private static let liked = ["Zoe", "Ava", "Evan", "Nathan", "Noelle", "Allison", "Samantha", "Susan", "Tom", "Serena", "Daniel", "Oliver", "Isha", "Matilda"]

    static func available() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { voice in
                voice.language.hasPrefix("en")
                    && !voice.identifier.hasPrefix("com.apple.speech.synthesis.voice.")
                    && !voice.identifier.hasPrefix("com.apple.eloquence.")
            }
            .sorted { score($0) > score($1) }
    }

    static var best: AVSpeechSynthesisVoice? { available().first }

    /// Whether a voice better than the stock compact ones is on the phone.
    static var hasNaturalVoice: Bool {
        available().contains { $0.quality.rawValue >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue }
    }

    private static func score(_ voice: AVSpeechSynthesisVoice) -> Int {
        var value = voice.quality.rawValue * 100
        if liked.contains(where: { voice.name.hasPrefix($0) }) { value += 20 }
        if voice.language == "en-US" { value += 5 }
        return value
    }
}
