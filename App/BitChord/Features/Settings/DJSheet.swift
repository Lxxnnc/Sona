import AVFoundation
import SwiftUI

/// The DJ: pick a vibe (or follow what is playing), choose how chatty it is and which voice, start it.
struct DJSheet: View {
    @ObservedObject private var dj = DJRuntime.shared
    @Environment(\.dismiss) private var dismiss
    @State private var vibe = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            background
            ScrollView {
                VStack(spacing: 22) {
                    header
                    if dj.isActive { liveCard } else { setupCard }
                    voiceCard
                    if !DJVoices.hasNaturalVoice { naturalVoiceHint }
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
        .onAppear { if vibe.isEmpty { vibe = dj.lastVibe } }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(16)
            .accessibilityLabel("Close")
        }
    }

    // MARK: - Pieces

    private var background: some View {
        ZStack {
            Color(white: 0.05)
            RadialGradient(colors: [Color.purple.opacity(dj.isActive ? 0.45 : 0.25), .clear],
                           center: .top, startRadius: 10, endRadius: 420)
                .animation(.easeInOut(duration: 0.6), value: dj.isActive)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                if dj.isActive {
                    ForEach(0..<2, id: \.self) { ring in
                        Circle()
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                            .frame(width: 96 + CGFloat(ring) * 26, height: 96 + CGFloat(ring) * 26)
                    }
                }
                Circle()
                    .fill(LinearGradient(colors: [Color(red: 0.62, green: 0.38, blue: 1), Color(red: 0.98, green: 0.36, blue: 0.62)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 84, height: 84)
                    .shadow(color: Color.purple.opacity(0.5), radius: 18, y: 6)
                Image(systemName: dj.isSpeaking ? "waveform" : "person.wave.2.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.variableColor.iterative, isActive: dj.isSpeaking)
            }
            .frame(height: 140)
            Text(dj.isActive ? "DJ is on" : "Your DJ")
                .font(SonaFont.text(.title, weight: .bold))
            Text(dj.isActive ? "Keeping \(dj.vibe) going" : "Songs for a mood, with a host between them")
                .font(SonaFont.text(.subheadline))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(.white.opacity(0.6))
                TextField("", text: $vibe, prompt: Text("Any mood, genre or moment").foregroundStyle(.white.opacity(0.4)))
                    .focused($typing)
                    .submitLabel(.go)
                    .onSubmit(begin)
                if !vibe.isEmpty {
                    Button { vibe = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(.white.opacity(0.09), in: Capsule())

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(DJRuntime.presets, id: \.self) { preset in
                    let selected = vibe == preset
                    Button { vibe = preset; typing = false } label: {
                        Text(preset)
                            .font(SonaFont.text(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(selected ? Color.white : Color.white.opacity(0.1), in: Capsule())
                            .foregroundStyle(selected ? Color.black : Color.white)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button(action: begin) {
                HStack(spacing: 8) {
                    if dj.isBuilding { ProgressView().tint(.black) }
                    Text(dj.isBuilding ? "Building your set…" : (vibe.trimmingCharacters(in: .whitespaces).isEmpty ? "Follow what's playing" : "Start the DJ"))
                        .font(SonaFont.text(.headline, weight: .semibold))
                }
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(dj.isBuilding)
        }
        .padding(18)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var liveCard: some View {
        VStack(spacing: 12) {
            Button { dj.speakNow() } label: {
                Label("Say something", systemImage: "mic.fill")
                    .font(SonaFont.text(.headline, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            Button(role: .destructive) { dj.stop() } label: {
                Text("Stop the DJ")
                    .font(SonaFont.text(.headline, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.42))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Color.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How much it talks")
                .font(SonaFont.text(.footnote, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
            HStack(spacing: 6) {
                ForEach(DJRuntime.Talk.allCases) { talk in
                    let selected = dj.talk == talk
                    Button { dj.talk = talk } label: {
                        Text(talk.title)
                            .font(SonaFont.text(.footnote, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(selected ? Color.white : Color.clear, in: Capsule())
                            .foregroundStyle(selected ? Color.black : Color.white.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(.white.opacity(0.09), in: Capsule())

            Divider().overlay(.white.opacity(0.08))

            HStack {
                Text("Voice")
                    .font(SonaFont.text(.body, weight: .medium))
                Spacer()
                Menu {
                    Picker("Voice", selection: $dj.voiceID) {
                        Text("Best available").tag("")
                        ForEach(DJVoices.available(), id: \.identifier) { voice in
                            Text("\(voice.name) · \(Self.quality(voice))").tag(voice.identifier)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(currentVoiceName).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .foregroundStyle(.white.opacity(0.65))
                }
                Button { dj.preview() } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hear this voice")
            }
        }
        .padding(18)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var naturalVoiceHint: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Get a more natural voice", systemImage: "person.crop.circle.badge.checkmark")
                .font(SonaFont.text(.subheadline, weight: .semibold))
            Text("Only the basic voices are on this iPhone, and they sound robotic. Download a free Premium one in Settings → Accessibility → Spoken Content → Voices → English (try Zoe or Ava), then come back. It's picked automatically.")
                .font(SonaFont.text(.footnote))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Helpers

    private var currentVoiceName: String {
        if dj.voiceID.isEmpty { return DJVoices.best.map { $0.name } ?? "Best available" }
        return AVSpeechSynthesisVoice(identifier: dj.voiceID)?.name ?? "Best available"
    }

    private func begin() {
        typing = false
        Task { await dj.start(vibe: vibe) }
    }

    private static func quality(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Basic"
        }
    }
}
