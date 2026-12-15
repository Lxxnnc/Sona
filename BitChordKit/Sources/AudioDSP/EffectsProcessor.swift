import Foundation

/// The listener's sound effects, read by every deck's chain: bass boost, tube-style warmth, stereo
/// width and reverb. One shared set of values, each a lock-free word, so the settings screen can
/// move them while the audio thread reads them.
public final class EffectsControl: @unchecked Sendable {
    public static let shared = EffectsControl()

    private let bassWord = AtomicWord(0)
    private let warmthWord = AtomicWord(0)
    private let reverbWord = AtomicWord(0)
    private let roomWord = AtomicWord(Int64(Float(0.5).bitPattern))
    private let widthWord = AtomicWord(Int64(Float(1).bitPattern))

    public init() {}

    private static func read(_ word: AtomicWord) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: word.load())) }
    private static func write(_ word: AtomicWord, _ value: Float) { word.store(Int64(value.bitPattern)) }

    /// Low-shelf boost below about 100 Hz, in dB: 0 to 12.
    public var bassDb: Float {
        get { Self.read(bassWord) }
        set { Self.write(bassWord, min(max(newValue, 0), 12)) }
    }

    /// Soft saturation, the warmth of a tube amp: 0 (none) to 1.
    public var warmth: Float {
        get { Self.read(warmthWord) }
        set { Self.write(warmthWord, min(max(newValue, 0), 1)) }
    }

    /// How much reverb is mixed in: 0 (none) to 1.
    public var reverb: Float {
        get { Self.read(reverbWord) }
        set { Self.write(reverbWord, min(max(newValue, 0), 1)) }
    }

    /// The size of the reverb's room: 0 (small) to 1 (a hall).
    public var room: Float {
        get { Self.read(roomWord) }
        set { Self.write(roomWord, min(max(newValue, 0), 1)) }
    }

    /// Stereo width: 1 leaves the image alone, under 1 narrows it, over 1 widens it (0.5 to 2).
    public var width: Float {
        get { Self.read(widthWord) }
        set { Self.write(widthWord, min(max(newValue, 0.5), 2)) }
    }

    /// Whether any effect is changing the sound.
    public var isActive: Bool {
        bassDb > 0.05 || warmth > 0.01 || reverb > 0.01 || abs(width - 1) > 0.01
    }

    public func reset() {
        bassDb = 0; warmth = 0; reverb = 0; room = 0.5; width = 1
    }
}

/// Runs the effects over stereo audio in place, with nothing allocated on the audio thread.
/// Anything but stereo passes through. Order: bass, warmth, width, reverb.
public final class EffectsProcessor: FloatAudioProcessor, @unchecked Sendable {

    private struct Comb {
        var buffer: UnsafeMutablePointer<Float>
        var size: Int
        var index = 0
        var store: Float = 0
    }

    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0
    }

    private struct RenderState {
        var sampleRate: Double = 0
        var channelCount = 0
        var shelf = (Biquad(), Biquad())
        var shelfGain: Float = -1
        var combs: UnsafeMutablePointer<Comb>?      // 2 channels x 8
        var allpasses: UnsafeMutablePointer<Comb>?  // 2 channels x 4
    }

    private static let combTunings = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let allpassTunings = [556, 441, 341, 225]
    private static let stereoSpread = 23

    private let control: EffectsControl
    private let render: UnsafeMutablePointer<RenderState>

    public init(control: EffectsControl = .shared) {
        self.control = control
        render = .allocate(capacity: 1)
        render.initialize(to: RenderState())
    }

    deinit {
        release()
        render.deallocate()
    }

    public func configure(sampleRate: Double, channelCount: Int) {
        release()
        let rs = render
        rs.pointee.sampleRate = sampleRate
        rs.pointee.channelCount = channelCount
        rs.pointee.shelfGain = -1
        guard channelCount == 2, sampleRate > 0 else { return }
        let scale = sampleRate / 44_100
        let combs = UnsafeMutablePointer<Comb>.allocate(capacity: 16)
        let allpasses = UnsafeMutablePointer<Comb>.allocate(capacity: 8)
        for channel in 0..<2 {
            let spread = channel * Self.stereoSpread
            for (i, tuning) in Self.combTunings.enumerated() {
                let size = max(Int(Double(tuning + spread) * scale), 8)
                let buffer = UnsafeMutablePointer<Float>.allocate(capacity: size)
                buffer.initialize(repeating: 0, count: size)
                (combs + channel * 8 + i).initialize(to: Comb(buffer: buffer, size: size))
            }
            for (i, tuning) in Self.allpassTunings.enumerated() {
                let size = max(Int(Double(tuning + spread) * scale), 8)
                let buffer = UnsafeMutablePointer<Float>.allocate(capacity: size)
                buffer.initialize(repeating: 0, count: size)
                (allpasses + channel * 4 + i).initialize(to: Comb(buffer: buffer, size: size))
            }
        }
        rs.pointee.combs = combs
        rs.pointee.allpasses = allpasses
    }

    private func release() {
        let rs = render
        if let combs = rs.pointee.combs {
            for i in 0..<16 { combs[i].buffer.deallocate() }
            combs.deallocate()
        }
        if let allpasses = rs.pointee.allpasses {
            for i in 0..<8 { allpasses[i].buffer.deallocate() }
            allpasses.deallocate()
        }
        rs.pointee.combs = nil
        rs.pointee.allpasses = nil
    }

    public func flush() {
        let rs = render
        rs.pointee.shelf = (Biquad(), Biquad())
        if let combs = rs.pointee.combs {
            for i in 0..<16 {
                combs[i].buffer.update(repeating: 0, count: combs[i].size)
                combs[i].index = 0
                combs[i].store = 0
            }
        }
        if let allpasses = rs.pointee.allpasses {
            for i in 0..<8 {
                allpasses[i].buffer.update(repeating: 0, count: allpasses[i].size)
                allpasses[i].index = 0
            }
        }
    }

    public func reset() {
        release()
        render.pointee = RenderState()
    }

    /// RBJ low shelf at 100 Hz.
    private static func shelf(gainDb: Float, sampleRate: Double) -> Biquad {
        let a = powf(10, gainDb / 40)
        let w0 = 2 * Float.pi * 100 / Float(sampleRate)
        let cosw = cosf(w0)
        let alpha = sinf(w0) / 2 * sqrtf(2)
        let sqrtA2alpha = 2 * sqrtf(a) * alpha
        let a0 = (a + 1) + (a - 1) * cosw + sqrtA2alpha
        var q = Biquad()
        q.b0 = a * ((a + 1) - (a - 1) * cosw + sqrtA2alpha) / a0
        q.b1 = 2 * a * ((a - 1) - (a + 1) * cosw) / a0
        q.b2 = a * ((a + 1) - (a - 1) * cosw - sqrtA2alpha) / a0
        q.a1 = -2 * ((a - 1) + (a + 1) * cosw) / a0
        q.a2 = ((a + 1) + (a - 1) * cosw - sqrtA2alpha) / a0
        return q
    }

    public func process(_ channels: DSPChannels) {
        guard channels.channelCount == 2, channels.frameCount > 0, control.isActive else { return }
        let rs = render
        guard rs.pointee.sampleRate > 0, let combs = rs.pointee.combs, let allpasses = rs.pointee.allpasses else { return }

        let bassDb = control.bassDb
        let warmth = control.warmth
        let reverb = control.reverb
        let room = control.room
        let width = control.width

        if bassDb > 0.05, abs(bassDb - rs.pointee.shelfGain) > 0.01 {
            var left = Self.shelf(gainDb: bassDb, sampleRate: rs.pointee.sampleRate)
            var right = left
            left.z1 = rs.pointee.shelf.0.z1; left.z2 = rs.pointee.shelf.0.z2
            right.z1 = rs.pointee.shelf.1.z1; right.z2 = rs.pointee.shelf.1.z2
            rs.pointee.shelf = (left, right)
            rs.pointee.shelfGain = bassDb
        }
        let useBass = bassDb > 0.05
        // Headroom for what the boost adds.
        let makeup = powf(10, -bassDb * 0.4 / 20)
        let drive = 1 + 4 * warmth
        let driveNorm = 1 / tanhf(drive)
        let feedback = 0.7 + room * 0.28
        let damp: Float = 0.2
        let wet = reverb * 0.6

        let left = channels.base(of: 0)
        let right = channels.base(of: 1)
        let stride = channels.stride

        for frame in 0..<channels.frameCount {
            var l = left[frame * stride]
            var r = right[frame * stride]

            if useBass {
                let y0 = rs.pointee.shelf.0.b0 * l + rs.pointee.shelf.0.z1
                rs.pointee.shelf.0.z1 = rs.pointee.shelf.0.b1 * l - rs.pointee.shelf.0.a1 * y0 + rs.pointee.shelf.0.z2
                rs.pointee.shelf.0.z2 = rs.pointee.shelf.0.b2 * l - rs.pointee.shelf.0.a2 * y0
                let y1 = rs.pointee.shelf.1.b0 * r + rs.pointee.shelf.1.z1
                rs.pointee.shelf.1.z1 = rs.pointee.shelf.1.b1 * r - rs.pointee.shelf.1.a1 * y1 + rs.pointee.shelf.1.z2
                rs.pointee.shelf.1.z2 = rs.pointee.shelf.1.b2 * r - rs.pointee.shelf.1.a2 * y1
                l = y0 * makeup
                r = y1 * makeup
            }

            if warmth > 0.01 {
                l = l * (1 - warmth) + warmth * tanhf(l * drive) * driveNorm
                r = r * (1 - warmth) + warmth * tanhf(r * drive) * driveNorm
            }

            if abs(width - 1) > 0.01 {
                let mid = (l + r) * 0.5
                let side = (l - r) * 0.5 * width
                l = mid + side
                r = mid - side
            }

            if reverb > 0.01 {
                let input = (l + r) * 0.015
                var outL: Float = 0
                var outR: Float = 0
                for i in 0..<8 {
                    outL += Self.comb(combs + i, input, feedback, damp)
                    outR += Self.comb(combs + 8 + i, input, feedback, damp)
                }
                for i in 0..<4 {
                    outL = Self.allpass(allpasses + i, outL)
                    outR = Self.allpass(allpasses + 4 + i, outR)
                }
                l += outL * wet * 3
                r += outR * wet * 3
            }

            left[frame * stride] = l
            right[frame * stride] = r
        }
    }

    @inline(__always)
    private static func comb(_ filter: UnsafeMutablePointer<Comb>, _ input: Float, _ feedback: Float, _ damp: Float) -> Float {
        let out = filter.pointee.buffer[filter.pointee.index]
        filter.pointee.store = out * (1 - damp) + filter.pointee.store * damp
        filter.pointee.buffer[filter.pointee.index] = input + filter.pointee.store * feedback
        filter.pointee.index += 1
        if filter.pointee.index >= filter.pointee.size { filter.pointee.index = 0 }
        return out
    }

    @inline(__always)
    private static func allpass(_ filter: UnsafeMutablePointer<Comb>, _ input: Float) -> Float {
        let buffered = filter.pointee.buffer[filter.pointee.index]
        let out = -input + buffered
        filter.pointee.buffer[filter.pointee.index] = input + buffered * 0.5
        filter.pointee.index += 1
        if filter.pointee.index >= filter.pointee.size { filter.pointee.index = 0 }
        return out
    }
}
