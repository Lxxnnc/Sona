// Renders and caches silent, softly lit 3:4 Lock Screen clips from the current album cover.
#if os(iOS)
import AVFoundation
import BitChordCore
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import CryptoKit
import Foundation
import MediaPlayer
import os
import UIKit

/// Gives iOS the portrait identity up front. The first frame and the movie become ready independently.
final class LockScreenPortrait: Sendable {
    let motion: Bool
    private let identifier: String
    private let video: Task<URL?, Never>

    // MediaPlayer can request the same preview concurrently, including before rendering starts.
    private struct Preview {
        var image: UIImage?
        var waiting: [(UIImage?) -> Void]? = []
    }
    private let preview = OSAllocatedUnfairLock(uncheckedState: Preview())

    @available(iOS 26.0, *)
    init(data: Data, motion: Bool, priority: TaskPriority) {
        self.motion = motion
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let id = (motion ? "ambient-v5-" : "still-v5-") + digest
        identifier = id
        video = Task.detached(priority: priority) { [preview] in
            func finish(_ frame: CGImage?) {
                let image = frame.map { UIImage(cgImage: $0) }
                let waiting = preview.withLockUnchecked { state -> [(UIImage?) -> Void] in
                    guard let callbacks = state.waiting else { return [] }
                    state.image = image
                    state.waiting = nil
                    return callbacks
                }
                for callback in waiting { callback(image) }
            }
            do {
                return try await StillCoverPortrait.make(from: data, motion: motion, identifier: id, onPreview: finish)
            } catch {
                finish(nil)
                if !Task.isCancelled {
                    DebugLog.w("LockArtwork", "Retaining the standard cover after portrait preparation failed", error: error)
                }
                return nil
            }
        }
    }

    func cancel() { video.cancel() }

    @available(iOS 26.0, *)
    func mediaArtwork() -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(artworkID: identifier, previewImageRequestHandler: { [preview] _, completion in
            let ready = preview.withLockUnchecked { state -> Bool in
                guard state.waiting != nil else { return true }
                state.waiting?.append(completion)
                return false
            }
            if ready { completion(preview.withLockUnchecked { $0.image }) }
        }, videoAssetFileURLRequestHandler: { [video] _, completion in
            Task { completion(await video.value) }
        })
    }
}

@available(iOS 26.0, *)
enum StillCoverPortrait {
    private static let width = 1080
    private static let height = 1440
    private static let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    // Software rendering also works while audio is playing behind a locked screen.
    private static let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    private static let shade = CGGradient(colorSpace: colorSpace, colorComponents: [
        0, 0, 0, 0.74,  0, 0, 0, 0.49,  0, 0, 0, 0.09,  0, 0, 0, 0
    ], locations: [0, 0.36, 0.78, 1], count: 4)
    private enum Failure: Error { case invalidImage, missingBuffer, unsupportedEncoder, incompleteVideo }

    static func make(from data: Data, motion: Bool, identifier: String, onPreview: (CGImage?) -> Void) async throws -> URL {
        let files = FileManager.default
        let directory = URL.cachesDirectory.appending(path: "com.music.bitchord/lock-portraits", directoryHint: .isDirectory)
        let destination = directory.appending(path: identifier + ".mp4")
        let temporary = directory.appending(path: UUID().uuidString + ".partial.mp4")
        do {
            try Task.checkCancellation()
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            if files.fileExists(atPath: destination.path) {
                onPreview(await NowPlayingInfoBuilder.firstFrame(of: destination, fitting: canvas.size))
                try files.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
            } else {
                defer {
                    if files.fileExists(atPath: temporary.path) { remove(temporary) }
                }
                let image = try render(data)
                try Task.checkCancellation()
                try await encode(image, motion: motion, to: temporary, onPreview: onPreview)
                try Task.checkCancellation()
                // Only expose completed files. Another player may have finished the same cover.
                if !files.fileExists(atPath: destination.path) {
                    try files.moveItem(at: temporary, to: destination)
                }
            }
            trim(directory, keeping: destination)
            return destination
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    // Keep the sleeve legible. Only the out-of-focus layers fill and crop to the portrait.
    private static func render(_ data: Data) throws -> CGImage {
        guard let cover = CIImage(data: data, options: [.applyOrientationProperty: true]),
              cover.extent.width > 0, cover.extent.height > 0 else { throw Failure.invalidImage }
        let x = canvas.width / cover.extent.width
        let y = canvas.height / cover.extent.height
        func centered(_ scale: CGFloat) -> CIImage {
            let scaled = cover.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
            return scaled.transformed(by: CGAffineTransform(translationX: canvas.midX - scaled.extent.midX,
                                                             y: canvas.midY - scaled.extent.midY))
        }

        // A smooth ramp at each open edge keeps the border of the cover from becoming
        // a visible line across the screen. Leave the center and any flush edges sharp.
        let sleeve = centered(min(x, y))
        let bounds = sleeve.extent
        func mask(inset: CGFloat, reach: CGFloat) -> CIImage {
            var mask = CIImage(color: .white).cropped(to: canvas)
            func fade(_ start: CGPoint, _ end: CGPoint) {
                let ramp = CIFilter.smoothLinearGradient()
                ramp.point0 = start
                ramp.point1 = end
                ramp.color0 = .black
                ramp.color1 = .white
                if let gradient = ramp.outputImage {
                    mask = gradient.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: mask])
                }
            }
            if bounds.height < canvas.height - 1 {
                let depth = min(inset, bounds.height * 0.22)
                fade(CGPoint(x: 0, y: bounds.minY - reach), CGPoint(x: 0, y: bounds.minY + depth))
                fade(CGPoint(x: 0, y: bounds.maxY + reach), CGPoint(x: 0, y: bounds.maxY - depth))
            }
            if bounds.width < canvas.width - 1 {
                let depth = min(inset, bounds.width * 0.22)
                fade(CGPoint(x: bounds.minX - reach, y: 0), CGPoint(x: bounds.minX + depth, y: 0))
                fade(CGPoint(x: bounds.maxX + reach, y: 0), CGPoint(x: bounds.maxX - depth, y: 0))
            }
            return mask.cropped(to: canvas)
        }
        func blend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
            foreground.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
            ]).cropped(to: canvas)
        }

        // Draw color from the actual cover in each region. The intermediate blur
        // carries local detail past the edge without repeating a face or title.
        let ambient = centered(max(x, y) * 1.15).clampedToExtent()
            .applyingGaussianBlur(sigma: 78)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 2.15])
        let extended = sleeve.clampedToExtent()
        let soft = blend(extended.applyingGaussianBlur(sigma: 38), over: ambient,
                         mask: mask(inset: 128, reach: 122))

        // Round the focus area into the corners so ornamental frames dissolve
        // into the light. Keep the center at its original contrast and scale.
        let focus = CIFilter.radialGradient()
        focus.center = CGPoint(x: canvas.midX, y: canvas.midY)
        focus.radius0 = Float(canvas.width * 0.44)
        focus.radius1 = Float(canvas.width * 0.68)
        focus.color0 = .white
        focus.color1 = .black
        let edges = mask(inset: 172, reach: 0)
        let detail = edges.applyingFilter("CIMultiplyCompositing", parameters: [
            kCIInputBackgroundImageKey: focus.outputImage?.cropped(to: canvas) ?? edges
        ])
        let artwork = blend(extended, over: soft, mask: detail)
            .composited(over: CIImage(color: .black).cropped(to: canvas))
            .applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: canvas.midX, y: canvas.midY),
                kCIInputRadiusKey: canvas.width * 0.48, kCIInputIntensityKey: 0.34
            ])
        guard let image = context.createCGImage(artwork, from: canvas, format: .BGRA8, colorSpace: colorSpace) else {
            throw Failure.invalidImage
        }
        return image
    }

    // Only the light at the edges moves. Rasterize the expensive artwork once,
    // then shade the clock and playback areas in opposite phases of a seamless loop.
    private static func frame(_ image: CGImage, light: CGFloat) throws -> CVReadOnlyPixelBuffer {
        var storage: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &storage) == kCVReturnSuccess,
              let buffer = storage, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw Failure.missingBuffer
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let pixels = CVPixelBufferGetBaseAddress(buffer),
              let drawing = CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace,
                                      bitmapInfo: bitmap),
              let shade else { throw Failure.missingBuffer }
        drawing.draw(image, in: canvas)
        let depth = canvas.height * 0.29
        let sweep = light * 52
        drawing.drawLinearGradient(shade, start: CGPoint(x: canvas.midX, y: canvas.maxY),
                                   end: CGPoint(x: canvas.midX + sweep, y: canvas.maxY - depth - sweep * 0.4),
                                   options: .drawsBeforeStartLocation)
        drawing.drawLinearGradient(shade, start: CGPoint(x: canvas.midX, y: 0),
                                   end: CGPoint(x: canvas.midX + sweep, y: depth - sweep * 0.4),
                                   options: .drawsBeforeStartLocation)
        return CVReadOnlyPixelBuffer(unsafeBuffer: buffer)
    }

    private static func encode(_ image: CGImage, motion: Bool, to url: URL, onPreview: (CGImage?) -> Void) async throws {
        let fps: Int32 = motion ? 8 : 4
        let count = Int(fps) * 6
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: count,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoAverageBitRateKey: 1_600_000
            ]
        ])
        guard writer.canAdd(input) else { throw Failure.unsupportedEncoder }
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        do {
            try writer.start()
            writer.startSession(atSourceTime: .zero)
            let still = motion ? nil : try frame(image, light: 0)
            for index in 0..<count {
                try Task.checkCancellation()
                let light = sin(2 * CGFloat.pi * CGFloat(index) / CGFloat(count))
                let sample = try still ?? autoreleasepool { try frame(image, light: light) }
                if index == 0 {
                    let first = sample.withUnsafeBuffer { buffer in
                        context.createCGImage(CIImage(cvPixelBuffer: buffer), from: canvas, format: .BGRA8, colorSpace: colorSpace)
                    }
                    onPreview(first)
                }
                try await receiver.append(sample, with: CMTime(value: Int64(index), timescale: fps))
            }
            writer.endSession(atSourceTime: CMTime(seconds: 6, preferredTimescale: 4))
            receiver.finish()
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.incompleteVideo }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }

    private static func remove(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) }
        catch { DebugLog.d("LockArtwork", "Could not remove an old portrait") }
    }

    private static func trim(_ directory: URL, keeping current: URL) {
        do {
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
            let contents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
            let now = Date()
            var bytes = 0
            let entries = try contents.map { file in
                let values = try file.resourceValues(forKeys: keys)
                return (file: file, modified: values.contentModificationDate ?? .distantPast, bytes: values.fileSize ?? 0)
            }
            for entry in entries.sorted(by: { $0.modified > $1.modified }) {
                let file = entry.file
                let age = now.timeIntervalSince(entry.modified)
                if file.lastPathComponent.hasSuffix(".partial.mp4") {
                    if age > 3600 { remove(file) }
                    continue
                }
                bytes += entry.bytes
                if file != current && (age > 7 * 86400 || bytes > 12 * 1024 * 1024) { remove(file) }
            }
        } catch {
            DebugLog.d("LockArtwork", "Portrait cache cleanup deferred")
        }
    }
}
#endif
