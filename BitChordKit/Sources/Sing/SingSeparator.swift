import CoreML
import Foundation

/// Two seconds of a song in, its vocals out, through the voice model. Not thread safe: one
/// separator serves one thread, since its buffers are its own.
public final class SingSeparator {
    public enum SeparatorError: Error, Equatable {
        case noSpectrogram
        case badShape
    }

    private static let input = "spectrum", output = "vocals_spectrum"

    private let model: MLModel
    private let spectrogram: SingSpectrogram
    private let spectrum: UnsafeMutablePointer<Float>
    private let vocals: UnsafeMutablePointer<Float>
    private let array: MLMultiArray

    /// Loads the compiled model at `url`. The Neural Engine takes it when it can; the CPU runs it
    /// otherwise, more slowly.
    public init(modelURL: URL, computeUnits: MLComputeUnits = .cpuAndNeuralEngine) throws {
        guard let spectrogram = SingSpectrogram() else { throw SeparatorError.noSpectrogram }
        self.model = try SingModelCache.model(at: modelURL, computeUnits: computeUnits)
        self.spectrogram = spectrogram
        let count = SingGeometry.spectrumCount
        spectrum = .allocate(capacity: count)
        spectrum.initialize(repeating: 0, count: count)
        vocals = .allocate(capacity: count)
        vocals.initialize(repeating: 0, count: count)
        let frames = SingGeometry.stftFrames
        array = try MLMultiArray(
            dataPointer: spectrum,
            shape: [1, NSNumber(value: 2 * SingGeometry.bins), NSNumber(value: frames), 2],
            dataType: .float32,
            strides: [NSNumber(value: 2 * SingGeometry.bins * frames * 2), NSNumber(value: frames * 2), 2, 1])
    }

    deinit {
        spectrum.deallocate()
        vocals.deallocate()
    }

    /// The vocals of `windowFrames` frames of stereo, into `vocalsLeft` and `vocalsRight`.
    public func separate(
        left: UnsafePointer<Float>, right: UnsafePointer<Float>,
        vocalsLeft: UnsafeMutablePointer<Float>, vocalsRight: UnsafeMutablePointer<Float>
    ) throws {
        spectrogram.analyze(left: left, right: right, into: spectrum)
        let features = try MLDictionaryFeatureProvider(dictionary: [Self.input: array])
        let result = try SingModelCache.predict(model, features)
        guard let answer = result.featureValue(for: Self.output)?.multiArrayValue, try read(answer) else {
            throw SeparatorError.badShape
        }
        spectrogram.synthesize(vocals, left: vocalsLeft, right: vocalsRight)
    }

    /// The model's answer into `vocals`, by its strides, whatever they are and whether it is
    /// float32 or float16.
    private func read(_ answer: MLMultiArray) throws -> Bool {
        let shape = answer.shape.map(\.intValue), strides = answer.strides.map(\.intValue)
        let frames = SingGeometry.stftFrames
        guard shape.count == 4, shape[1] == 2 * SingGeometry.bins, shape[2] == frames, shape[3] == 2 else { return false }
        guard answer.dataType == .float32 || answer.dataType == .float16 else { return false }
        let (s1, s2, s3) = (strides[1], strides[2], strides[3])
        let into = vocals
        if answer.dataType == .float32 {
            answer.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: Float.self)
                for row in 0..<(2 * SingGeometry.bins) {
                    for frame in 0..<frames {
                        for part in 0..<2 {
                            into[(row * frames + frame) * 2 + part] = values[row * s1 + frame * s2 + part * s3]
                        }
                    }
                }
            }
        } else {
            answer.withUnsafeBytes { raw in
                let values = raw.bindMemory(to: UInt16.self)
                for row in 0..<(2 * SingGeometry.bins) {
                    for frame in 0..<frames {
                        for part in 0..<2 {
                            let bits = values[row * s1 + frame * s2 + part * s3]
                            into[(row * frames + frame) * 2 + part] = Float(Float16(bitPattern: bits))
                        }
                    }
                }
            }
        }
        return true
    }
}

/// The voice model, loaded once for the whole app.
///
/// Each deck has its own stream and so its own separator, and loading the model onto the Neural
/// Engine is the slow part of turning Sing on (many seconds the first time). Every separator takes
/// the same loaded model from here, so the next song, on the other deck, doesn't load it again, and
/// ``prewarm(url:)`` can do the loading before anyone is waiting for it.
public enum SingModelCache {
    private static let lock = NSLock()
    private static let predictLock = NSLock()
    nonisolated(unsafe) private static var entry: (url: URL, units: MLComputeUnits, model: MLModel)?
    nonisolated(unsafe) private static var warming = false

    static func model(at url: URL, computeUnits: MLComputeUnits) throws -> MLModel {
        lock.lock()
        defer { lock.unlock() }
        if let entry, entry.url == url, entry.units == computeUnits { return entry.model }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let model = try MLModel(contentsOf: url, configuration: configuration)
        entry = (url, computeUnits, model)
        return model
    }

    /// One prediction at a time: both decks can be separating at once during a blend, and the
    /// model's own buffers aren't ours to share.
    static func predict(_ model: MLModel, _ features: MLFeatureProvider) throws -> MLFeatureProvider {
        predictLock.lock()
        defer { predictLock.unlock() }
        return try model.prediction(from: features)
    }

    /// Loads the model and runs it once on silence, off the audio and main threads, so the Neural
    /// Engine's one-time preparation is spent now.
    public static func prewarm(url: URL) {
        lock.lock()
        let skip = warming || (entry?.url == url)
        if !skip { warming = true }
        lock.unlock()
        guard !skip else { return }
        let thread = Thread {
            defer {
                lock.lock()
                warming = false
                lock.unlock()
            }
            guard let separator = try? SingSeparator(modelURL: url) else { return }
            let frames = SingGeometry.windowFrames
            let silence = [Float](repeating: 0, count: frames)
            var voiceL = silence, voiceR = silence
            silence.withUnsafeBufferPointer { quiet in
                voiceL.withUnsafeMutableBufferPointer { vl in
                    voiceR.withUnsafeMutableBufferPointer { vr in
                        try? separator.separate(left: quiet.baseAddress!, right: quiet.baseAddress!,
                                                vocalsLeft: vl.baseAddress!, vocalsRight: vr.baseAddress!)
                    }
                }
            }
        }
        thread.name = "Sing prewarm"
        thread.qualityOfService = .utility
        thread.start()
    }
}
