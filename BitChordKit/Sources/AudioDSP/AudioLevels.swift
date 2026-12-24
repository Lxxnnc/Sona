import Foundation

/// Bass, mid and treble loudness and a beat pulse, measured from the audio as it plays, for visuals
/// (the player's shaders). Written on the audio thread, read from anywhere without waiting.
public final class AudioLevels: @unchecked Sendable {
    public static let shared = AudioLevels()

    /// Visuals that read the levels ask for them here; with none on screen the audio thread skips the analysis.
    public nonisolated(unsafe) static var wanted = false
    private static let lock = NSLock()
    private nonisolated(unsafe) static var users = 0
    public static func acquire() { lock.lock(); users += 1; wanted = true; lock.unlock() }
    public static func release() { lock.lock(); users = max(users - 1, 0); wanted = users > 0; lock.unlock() }

    private let lowMid = AtomicWord()
    private let highBeat = AtomicWord()
    private let stamp = AtomicWord()

    public struct Reading: Sendable {
        public var bass: Float, mid: Float, treble: Float, beat: Float
    }

    /// The latest reading, each value 0...1.
    public func read() -> Reading {
        let (bass, mid) = FloatPair.unpack(lowMid.load())
        let (treble, beat) = FloatPair.unpack(highBeat.load())
        return Reading(bass: bass, mid: mid, treble: treble, beat: beat)
    }

    /// How long ago the audio thread last measured a block. Large when the sound has stopped, so a
    /// reader doesn't act on the last reading forever.
    public func secondsSincePublish() -> Double {
        let last = UInt64(bitPattern: stamp.load())
        guard last > 0 else { return .infinity }
        return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- last) / 1_000_000_000
    }

    func publish(bass: Float, mid: Float, treble: Float, beat: Float) {
        lowMid.store(FloatPair.pack(bass, mid))
        highBeat.store(FloatPair.pack(treble, beat))
        stamp.store(Int64(bitPattern: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)))
    }
}

/// Measures one block at a time with three one-pole filters, so it costs a few multiplies a sample.
/// Not thread-safe: it belongs to the audio thread.
public final class LevelMeter: @unchecked Sendable {
    private var sampleRate: Double = 44_100
    private var lowState: Float = 0
    private var midState: Float = 0
    private var bassEnv: Float = 0, midEnv: Float = 0, trebleEnv: Float = 0
    private var bassPeak: Float = 0.05, midPeak: Float = 0.05, treblePeak: Float = 0.05
    private var bassAverage: Float = 0
    private var beatEnv: Float = 0
    private var sinceBeat: Float = 1

    public init() {}

    public func configure(sampleRate: Double) {
        self.sampleRate = max(sampleRate, 8_000)
        flush()
    }

    public func flush() {
        lowState = 0; midState = 0
        bassEnv = 0; midEnv = 0; trebleEnv = 0
        bassAverage = 0; beatEnv = 0; sinceBeat = 1
    }

    public func process(_ channels: DSPChannels) {
        let frames = channels.frameCount
        guard AudioLevels.wanted, frames > 0, channels.channelCount > 0 else { return }
        let left = channels.base(of: 0)
        let right = channels.channelCount > 1 ? channels.base(of: 1) : left
        let stride = channels.stride
        let lowCoef = 1 - expf(-2 * Float.pi * 150 / Float(sampleRate))
        let midCoef = 1 - expf(-2 * Float.pi * 2_000 / Float(sampleRate))
        var bassSum: Float = 0, midSum: Float = 0, trebleSum: Float = 0
        var index = 0
        for _ in 0..<frames {
            let x = 0.5 * (left[index] + right[index])
            lowState += lowCoef * (x - lowState)
            midState += midCoef * (x - midState)
            let bassSample = lowState
            let midSample = midState - lowState
            let trebleSample = x - midState
            bassSum += bassSample * bassSample
            midSum += midSample * midSample
            trebleSum += trebleSample * trebleSample
            index += stride
        }
        let n = Float(frames)
        let dt = n / Float(sampleRate)
        var bass = (bassSum / n).squareRoot()
        var mid = (midSum / n).squareRoot()
        var treble = (trebleSum / n).squareRoot()
        // Slow automatic gain so quiet and loud tracks both fill the range.
        let decay = expf(-dt / 4)
        bassPeak = max(bass, bassPeak * decay, 0.02)
        midPeak = max(mid, midPeak * decay, 0.02)
        treblePeak = max(treble, treblePeak * decay, 0.01)
        bass = min(bass / bassPeak, 1)
        mid = min(mid / midPeak, 1)
        treble = min(treble / treblePeak, 1)
        // Fast rise, slower fall.
        let fall = expf(-dt / 0.12)
        bassEnv = max(bass, bassEnv * fall)
        midEnv = max(mid, midEnv * fall)
        trebleEnv = max(treble, trebleEnv * fall)
        // A beat is bass jumping well above its recent average.
        sinceBeat += dt
        bassAverage += (bass - bassAverage) * min(dt / 0.8, 1)
        if bass > bassAverage * 1.35 + 0.08, bass > 0.35, sinceBeat > 0.22 {
            beatEnv = 1
            sinceBeat = 0
        } else {
            beatEnv *= expf(-dt / 0.16)
        }
        AudioLevels.shared.publish(bass: bassEnv, mid: midEnv, treble: trebleEnv, beat: beatEnv)
    }
}
