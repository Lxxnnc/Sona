import AVFoundation
import AVKit
import PlaybackPolicy
import SwiftUI

// Ports ui/player/AudioOutputSheet.kt and AudioOutput.kt. Android listed the phone's outputs and
// switched by telling its own player which sink to render into; iOS doesn't let an app list or pick
// outputs, so the sheet shows where the music is going now, adds a dedicated AirPlay & Bluetooth
// route row (Android's Cast row equivalent), a visible ThinSlider volume bar, and Audio Pipeline.

/// Where the music is coming out, and how loud: the active output, the AirPlay/Bluetooth switcher
/// row, live system volume, and the way into the audio pipeline.
struct AudioOutputSheet: View {
    let accountName: String?
    /// Read in the sheet so a route change updates the displayed gain while it is open.
    let makePipeline: () -> AudioPipeline
    var isPlaying = false
    var tintWash: Color? = nil

    @State private var showingPipeline = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.audioOutput)
                .font(SonaFont.text(.title3, weight: .bold))
                .foregroundStyle(.white)
                .padding(.leading, 4)
                .padding(.bottom, 14)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 6) {
                ForEach(shownOutputs) { device in
                    OutputRow(device: device, label: PlayerOutputLabel.label(for: device, accountName: accountName))
                }
                AirPlayPickerRow()
            }

            Spacer().frame(height: 10)
            SystemVolumeRow()

            Spacer().frame(height: 6)
            PipelineRow(summary: AudioOutputStatus.shared.current.summary) {
                showingPipeline = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .fittedSheet()
        .presentationCornerRadius(26)
        .sheet(isPresented: $showingPipeline) {
            AudioPipelineSheet(pipeline: makePipeline(), isPlaying: isPlaying)
                .presentationDetents([.large])
                .presentationBackground { PlayerSheetGlassBackdrop(tintWash: tintWash) }
                .presentationCornerRadius(26)
                // White-on-glass like the sheet it opens from, whatever the system appearance.
                .preferredColorScheme(.dark)
        }
        .accessibilityIdentifier("nowPlaying.outputSheet")
    }

    /// The route's outputs, read live so a route change while the sheet is up shows in its rows
    /// (the player that presents it follows the audio session), or the phone itself before the
    /// session has reported one.
    private var shownOutputs: [AudioRouting.Device] {
        let outputs = AudioOutputStatus.shared.current.outputs
        if !outputs.isEmpty { return outputs }
        return [AudioRouting.Device(id: "phone", portType: .builtInSpeaker, name: "", kind: .phone, isActive: true)]
    }
}

private struct OutputSheetCardModifier: ViewModifier {
    var active: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background(shape.fill(Color.white.opacity(active ? 0.105 : 0.05)))
            .overlay(shape.strokeBorder(Color.white.opacity(active ? 0.14 : 0.07), lineWidth: 0.5))
    }
}

/// One output. The playing one is lit and says so. Tapping opens the native iOS route picker.
private struct OutputRow: View {
    let device: AudioRouting.Device
    let label: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: PlayerOutputLabel.symbol(for: device.kind))
                .font(SonaFont.sized(18, weight: .medium))
                .foregroundStyle(.white.opacity(device.isActive ? 1 : 0.72))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(device.isActive ? 0.16 : 0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.body.weight(device.isActive ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(device.isActive ? 1 : 0.88))
                    .lineLimit(1)
                if device.isActive {
                    Text(L10n.audioOutputPlaying)
                        .font(SonaFont.text(.footnote))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer(minLength: 0)
            if device.isActive {
                Image(systemName: AppSymbol.check)
                    .font(SonaFont.text(.body, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .modifier(OutputSheetCardModifier(active: device.isActive))
        // Nearly transparent rather than hidden: a hidden view takes no touches.
        .overlay { PlayerRoutePicker(invisible: true) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("output.route")
    }
}

/// Dedicated external speaker & AirPlay switcher row (mirrors Android's `CastRow`).
private struct AirPlayPickerRow: View {
    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "airplayaudio")
                .font(SonaFont.sized(18, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text("AirPlay")
                    .font(SonaFont.text(.body))
                    .foregroundStyle(.white.opacity(0.88))
                Text("AirPods, AirPlay and Bluetooth speakers")
                    .font(SonaFont.text(.footnote))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: AppSymbol.chevronRight)
                .font(SonaFont.text(.footnote, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
                .flipsForRightToLeftLayoutDirection(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .modifier(OutputSheetCardModifier())
        .overlay { PlayerRoutePicker(invisible: true) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("output.airplay")
    }
}

/// The system's route picker, stretched over whatever it sits on so the whole row is the button.
struct PlayerRoutePicker: UIViewRepresentable {
    /// Draws no glyph of its own, for covering a row that already says what it is.
    var invisible = false

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = invisible ? .clear : .white
        picker.activeTintColor = invisible ? .clear : .white
        return picker
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// Drills into the audio pipeline. Its subtitle is what's actually leaving the phone, read live,
/// so the row says it before anyone taps in for the rest of the chain.
private struct PipelineRow: View {
    let summary: String
    let action: () -> Void

    var body: some View {
        Button(action: {
            Haptics.shared.play(.select)
            action()
        }) {
            HStack(spacing: 13) {
                Image(systemName: "waveform")
                    .font(SonaFont.sized(17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.audioPipeline)
                        .font(SonaFont.text(.body))
                        .foregroundStyle(.white.opacity(0.88))
                    Text(summary)
                        .font(SonaFont.text(.footnote))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: AppSymbol.chevronRight)
                    .font(SonaFont.text(.footnote, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .flipsForRightToLeftLayoutDirection(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .modifier(OutputSheetCardModifier())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("output.pipeline")
    }
}

/// The phone's media volume in the sheet: dynamic speaker glyph and glowing `ThinSlider`, matching Android.
private struct SystemVolumeRow: View {
    @State private var volumeLevel: Double = Double(AVAudioSession.sharedInstance().outputVolume)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: volumeLevel <= 0.005 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(SonaFont.text(.body))
                .foregroundStyle(.white.opacity(0.65))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22)
                .accessibilityHidden(true)
            PlayerSystemVolumeSlider(onLevelChange: { volumeLevel = $0 }, idleHeight: 6, activeHeight: 10)
                .frame(height: 32)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .modifier(OutputSheetCardModifier())
    }
}
