import AVFoundation
import SwiftUI

/// The DJ: pick a vibe (or follow what is playing), choose how chatty it is, and start it.
struct DJSheet: View {
    @ObservedObject private var dj = DJRuntime.shared
    @Environment(\.dismiss) private var dismiss
    @State private var vibe = ""

    var body: some View {
        NavigationStack {
            Form {
                if dj.isActive {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: dj.isSpeaking ? "waveform" : "person.wave.2.fill")
                                .font(.title2)
                                .symbolEffect(.variableColor.iterative, isActive: dj.isSpeaking)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("DJing \(dj.vibe)").font(SonaFont.text(.headline, weight: .semibold))
                                Text("Songs are added as you go.").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Button("Say something now") { dj.speakNow() }
                        Button("Stop the DJ", role: .destructive) { dj.stop() }
                    }
                } else {
                    Section {
                        TextField("Any mood, genre or moment", text: $vibe)
                            .submitLabel(.go)
                            .onSubmit(begin)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(DJRuntime.presets, id: \.self) { preset in
                                    Button(preset) { vibe = preset }
                                        .font(SonaFont.text(.subheadline, weight: .semibold))
                                        .padding(.horizontal, 14).padding(.vertical, 8)
                                        .background(vibe == preset ? Color.white : Color.white.opacity(0.14), in: Capsule())
                                        .foregroundStyle(vibe == preset ? Color.black : Color.white)
                                        .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    } header: {
                        Text("Vibe")
                    } footer: {
                        Text("Leave it empty to follow the song that is playing now.")
                    }
                    Section {
                        Button(action: begin) {
                            HStack {
                                Text(dj.isBuilding ? "Building your set…" : "Start the DJ")
                                    .font(SonaFont.text(.headline, weight: .semibold))
                                Spacer()
                                if dj.isBuilding { ProgressView() }
                            }
                        }
                        .disabled(dj.isBuilding)
                    }
                }
                Section {
                    Picker("Talks", selection: $dj.talk) {
                        ForEach(DJRuntime.Talk.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Voice", selection: $dj.voiceID) {
                        Text("Best available").tag("")
                        ForEach(DJRuntime.voices(), id: \.identifier) { voice in
                            Text("\(voice.name) · \(Self.quality(voice))").tag(voice.identifier)
                        }
                    }
                } header: {
                    Text("Voice")
                } footer: {
                    Text("Enhanced and Premium voices sound much more natural. Download one in Settings → Accessibility → Spoken Content → Voices.")
                }
            }
            .navigationTitle("DJ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { if vibe.isEmpty { vibe = dj.lastVibe } }
        }
    }

    private func begin() {
        Task { await dj.start(vibe: vibe) }
    }

    private static func quality(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Standard"
        }
    }
}
