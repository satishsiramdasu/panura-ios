import AVFoundation
import VideoToolbox

/// A picture the screen cannot show (HEVC, HDR, Dolby Vision) made into H.264
/// in standard colour while it plays. The picture half of `LocalStream`.
///
/// The system's compositor does the hard part: it decodes, maps HDR down into
/// standard range, turns the frame upright and fits it into 1080p. Upright,
/// because a transport stream has no flag for a turned picture; 1080p, because
/// a TV gains nothing from 4K arriving over this phone's own Wi-Fi.
enum LivePicture {
    static func composition(for video: AVAssetTrack, length: CMTime) async throws -> AVVideoComposition {
        let (size, turn, nominal) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let upright = CGRect(origin: .zero, size: size).applying(turn)
        let long = max(upright.width, upright.height), short = min(upright.width, upright.height)
        guard short >= 2 else { throw LocalStream.Failure.unsupported }
        // The box H.264 level 4 is about: a 2.4:1 film held only to 1080 lines
        // would be 2592 across, more than the older Chromecasts take.
        let scale = min(1, 1920 / long, 1080 / short)
        let render = CGSize(width: even(upright.width * scale), height: even(upright.height * scale))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layer.setTransform(
            turn
                .concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
                .concatenating(CGAffineTransform(
                    scaleX: render.width / upright.width, y: render.height / upright.height
                )),
            at: .zero
        )
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: length)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = render
        // Slow motion is recorded at up to 240 a second, which no TV shows.
        let rate = nominal > 1 ? min(Double(nominal), 60) : 30
        composition.frameDuration = CMTime(value: CMTimeValue((90_000 / rate).rounded()), timescale: 90_000)
        // Asking for standard colour is what makes the compositor map HDR.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    private static func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded() * 2) }

    static let frameSettings: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    ]
}

/// Frames out of a reader, compressed one after the other, with a keyframe
/// wherever a piece has to begin.
final class ConvertedPicture {
    private let output: AVAssetReaderOutput
    private let encoder: PictureEncoder
    private var edges: ArraySlice<CMTime>
    private var over = false

    init(output: AVAssetReaderOutput, encoder: PictureEncoder, edges: ArraySlice<CMTime>) {
        self.output = output
        self.encoder = encoder
        self.edges = edges
    }

    var failed: Bool { encoder.failed }

    /// The next frame, compressed. Nil at the end, and once something broke.
    func next() -> CMSampleBuffer? {
        while true {
            if let sample = encoder.take() { return sample }
            if over || encoder.failed { return nil }
            autoreleasepool {
                guard let frame = output.copyNextSampleBuffer() else {
                    over = true
                    encoder.finish()
                    return
                }
                guard let image = CMSampleBufferGetImageBuffer(frame) else { return }
                let time = CMSampleBufferGetPresentationTimeStamp(frame)
                var begins = false
                while let edge = edges.first, time >= edge {
                    edges.removeFirst()
                    begins = true
                }
                encoder.encode(image, at: time, keyframe: begins)
            }
        }
    }
}

/// The phone's H.264 encoder. No B-frames: a frame is shown in the order it is
/// sent, so its two timestamps are one.
final class PictureEncoder {
    private let session: VTCompressionSession
    /// Compressed frames arrive on the encoder's own thread.
    private let lock = NSLock()
    private var ready: [CMSampleBuffer] = []
    private var broken = false

    init?(size: CGSize, rate: Double) {
        var made: VTCompressionSession?
        guard VTCompressionSessionCreate(
            allocator: nil, width: Int32(size.width), height: Int32(size.height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made
        ) == noErr, let made else { return nil }
        session = made

        let bits = min(12_000_000, max(1_000_000, Double(size.width * size.height) * rate * 0.1))
        let settings: [(CFString, CFTypeRef)] = [
            // As fast as it goes, not at the speed of a camera.
            (kVTCompressionPropertyKey_RealTime, NSNumber(value: false)),
            (kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, NSNumber(value: true)),
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel),
            (kVTCompressionPropertyKey_AllowFrameReordering, NSNumber(value: false)),
            (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: Int(bits))),
            (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: rate)),
            // The pieces place the keyframes; nothing else should.
            (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: 30)),
            (kVTCompressionPropertyKey_ColorPrimaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2),
            (kVTCompressionPropertyKey_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2),
            (kVTCompressionPropertyKey_YCbCrMatrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2),
        ]
        // One an encoder does not know is one it does without.
        for (key, value) in settings { VTSessionSetProperty(made, key: key, value: value) }
        VTCompressionSessionPrepareToEncodeFrames(made)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    /// iOS takes the encoder away from an app that leaves the screen.
    var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return broken
    }

    func encode(_ image: CVImageBuffer, at time: CMTime, keyframe: Bool) {
        let options = keyframe ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: image, presentationTimeStamp: time, duration: .invalid,
            frameProperties: options, infoFlagsOut: nil
        ) { [weak self] status, _, sample in
            self?.finished(status, sample)
        }
        if status != noErr { finished(status, nil) }
    }

    private func finished(_ status: OSStatus, _ sample: CMSampleBuffer?) {
        lock.lock()
        defer { lock.unlock() }
        if status != noErr {
            broken = true
        } else if let sample {
            ready.append(sample)
        }
    }

    func take() -> CMSampleBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return ready.isEmpty ? nil : ready.removeFirst()
    }

    /// Waits for every frame handed in.
    func finish() {
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }
}
