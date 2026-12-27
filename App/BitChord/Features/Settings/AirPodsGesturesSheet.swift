import SwiftUI

/// Nod twice or shake your head to run a player action, with a live test.
struct AirPodsGesturesSheet: View {
    @ObservedObject private var gestures = AirPodsGestures.shared
    @State private var flash: HeadGesture?

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Text("AirPods gestures")
                    .font(.title2.weight(.bold))
                    .padding(.top, 24)
                HStack(alignment: .top, spacing: 16) {
                    gestureCard(.nod, symbol: "arrow.up.arrow.down", action: $gestures.nodAction)
                    gestureCard(.shake, symbol: "arrow.left.arrow.right", action: $gestures.shakeAction)
                }
                .padding(.horizontal, 20)

                VStack(spacing: 0) {
                    Toggle("Head gestures", isOn: $gestures.enabled)
                        .padding(16)
                    Divider().padding(.leading, 16)
                    Toggle("Chime on activation", isOn: $gestures.chime)
                        .padding(16)
                }
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Sensitivity")
                        Spacer()
                        Text(sensitivityLabel).foregroundStyle(.secondary)
                    }
                    Slider(value: $gestures.sensitivity, in: 0...1)
                    Divider()
                    Text(testText)
                        .font(.subheadline)
                        .foregroundStyle(flash == nil ? Color.secondary : Color.primary)
                        .animation(.easeOut(duration: 0.2), value: flash)
                    Text(AirPodsGestures.supported
                         ? "Works with AirPods Pro, AirPods Max and AirPods (3rd generation or later). Put them in and play something."
                         : "This device or its headphones don't report head motion.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 30)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { gestures.testing = true }
        .onDisappear { gestures.testing = false }
        .onChange(of: gestures.lastGestureAt) { _, _ in
            flash = gestures.lastGesture
            Task {
                try? await Task.sleep(for: .seconds(1.8))
                flash = nil
            }
        }
    }

    private var sensitivityLabel: String {
        gestures.sensitivity < 0.34 ? "Low" : gestures.sensitivity < 0.67 ? "Medium" : "High"
    }

    private var testText: String {
        if let flash { return "\(flash.title) detected" }
        if !gestures.enabled { return "Turn on head gestures, then try a nod and a shake." }
        return gestures.connected ? "Try a nod and a shake" : "Waiting for your AirPods…"
    }

    private func gestureCard(_ gesture: HeadGesture, symbol: String, action: Binding<HeadGestureAction>) -> some View {
        let lit = flash == gesture
        return VStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.white.opacity(lit ? 0.22 : 0.08))
                Image(systemName: "face.smiling.inverse")
                    .font(.system(size: 40))
                    .foregroundStyle(.gray)
                Image(systemName: symbol)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .offset(x: gesture == .nod ? 52 : 0, y: gesture == .nod ? 0 : 56)
            }
            .frame(width: 100, height: 100)
            .scaleEffect(lit ? 1.06 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: lit)
            Text(gesture.title).font(.subheadline).foregroundStyle(.secondary)
            Menu {
                Picker(gesture.title, selection: action) {
                    ForEach(HeadGestureAction.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(action.wrappedValue.label).font(.headline)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .foregroundStyle(.primary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
