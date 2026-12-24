import AVFoundation
import VideoToolbox
import XCTest
@testable import PanuraPlayer

/// A video on this phone, cut and converted while it is watched. Every segment
/// is taken apart here; the ones attached can be played by hand.
final class LocalStreamTests: XCTestCase {
    private var files: [URL] = []

    override func tearDown() {
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    func testAnH264PictureIsCopied() async throws {
        let file = try await clip(.h264, size: CGSize(width: 640, height: 360), seconds: 12, sound: true)
        let copies = await LocalStream.canCopy(file)
        XCTAssertTrue(copies)
        let stream = try await LocalStream.open(file, audioTrack: 0)
        defer { stream.close() }
        let segments = try check(stream, size: CGSize(width: 640, height: 360), seconds: 12, sound: true)
        XCTAssertGreaterThan(segments.count, 2)
        attach(stream, segments, "copied")
    }

    /// Held upright, as phones are: the picture itself has to be turned.
    func testATurnedPictureIsConvertedUpright() async throws {
        let file = try await clip(
            .h264, size: CGSize(width: 1280, height: 720), seconds: 14, sound: true,
            turn: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 720, ty: 0)
        )
        let stream = try await LocalStream.open(file, audioTrack: 0, converting: true)
        defer { stream.close() }
        let segments = try check(stream, size: CGSize(width: 720, height: 1280), seconds: 14, sound: true)
        attach(stream, segments, "turned")

        // Back to the beginning, the end, and the middle: each segment is what
        // it was the first time, wherever the reading began.
        for n in [0, segments.count - 1, 1] {
            let start = Date()
            let again = try Segment(XCTUnwrap(stream.segment(n)))
            print("LIVE skip to \(n): \(ms(start)) ms")
            XCTAssertEqual(again.video.first?.pts, segments[n].video.first?.pts)
            XCTAssertEqual(again.video.count, segments[n].video.count)
        }
    }

    /// What an iPhone records, near enough, and wide as a film is.
    func testHDRBecomesStandardColour() async throws {
        let file: URL
        do {
            file = try await clip(.hevc, size: CGSize(width: 2560, height: 1080), seconds: 4, sound: true, hdr: true)
        } catch Fixture.unavailable {
            throw XCTSkip("no HEVC encoder on this Mac")
        }
        let copies = await LocalStream.canCopy(file)
        XCTAssertFalse(copies)
        let reason = await CastTranscoder.reason(for: file, target: .chromecast)
        XCTAssertEqual(reason, .hdr)
        let start = Date()
        let stream = try await LocalStream.open(file, audioTrack: 0, converting: true)
        defer { stream.close() }
        print("LIVE first HDR segment: \(ms(start)) ms")
        let segments = try check(stream, size: CGSize(width: 1920, height: 810), seconds: 4, sound: true)
        attach(stream, segments, "hdr")
    }

    func testAFileWithNothingToReadIsRefused() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("broken.mp4")
        files.append(file)
        try Data(repeating: 7, count: 4_000).write(to: file)
        for converting in [false, true] {
            do {
                _ = try await LocalStream.open(file, audioTrack: nil, converting: converting)
                XCTFail("opened a file with nothing in it")
            } catch {}
        }
    }

    // MARK: checking

    private func check(
        _ stream: LocalStream, size: CGSize, seconds: Double, sound: Bool
    ) throws -> [Segment] {
        let playlist = stream.playlist(root: "http://phone/" + stream.path)
        let lengths = playlist.split(separator: "\n").filter { $0.hasPrefix("#EXTINF:") }
            .compactMap { Double($0.dropFirst(8).dropLast()) }
        XCTAssertEqual(lengths.reduce(0, +), seconds, accuracy: 0.3)
        XCTAssertGreaterThanOrEqual(lengths.min() ?? 0, 0.95, "a sliver of a segment")
        XCTAssertTrue(playlist.contains("http://phone/local/\(stream.token)/0.ts"))

        var segments: [Segment] = []
        var edge = 2.0
        for (n, length) in lengths.enumerated() {
            let start = Date()
            let segment = try Segment(XCTUnwrap(stream.segment(n), "segment \(n)"))
            print("LIVE segment \(n) of \(length) s: \(ms(start)) ms, \(segment.size) bytes")
            let first = try XCTUnwrap(segment.video.first, "segment \(n) has no picture")
            XCTAssertTrue(first.isKeyframe, "segment \(n) begins mid-picture")
            XCTAssertEqual(first.size, size, "segment \(n)")
            XCTAssertEqual(first.pts, edge, accuracy: 0.05, "segment \(n) begins elsewhere")
            for (a, b) in zip(segment.video, segment.video.dropFirst()) {
                XCTAssertGreaterThan(b.dts, a.dts)
            }
            if let last = segments.last?.video.last { XCTAssertGreaterThan(first.dts, last.dts) }
            XCTAssertEqual(Double(segment.video.count), length * 30, accuracy: 2, "segment \(n)")
            if sound {
                XCTAssertEqual(Double(segment.sound.count), length * 48_000 / 1024, accuracy: 4, "segment \(n)")
                if let a = segments.last?.sound.last, let b = segment.sound.first {
                    XCTAssertEqual(b - a, 1024 / 48_000, accuracy: 0.002, "a hole in the sound before \(n)")
                }
            } else {
                XCTAssertTrue(segment.sound.isEmpty)
            }
            segments.append(segment)
            edge += length
        }
        XCTAssertNil(stream.segment(lengths.count))
        return segments
    }

    private func attach(_ stream: LocalStream, _ segments: [Segment], _ name: String) {
        var parts = segments.enumerated().map { ("\($0.offset).ts", $0.element.data) }
        parts.append(("index.m3u8", Data(stream.playlist(root: ".").replacingOccurrences(of: "./", with: "").utf8)))
        for (file, data) in parts {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.data")
            attachment.name = "\(name)-\(file)"
            attachment.lifetime = .keepAlways
            add(attachment)
            // Attachments are lost outside of Xcode.
            if let folder = ProcessInfo.processInfo.environment["PIECES"] {
                try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(file)"))
            }
        }
    }

    private func ms(_ start: Date) -> Int { Int(Date().timeIntervalSince(start) * 1000) }

    // MARK: making files

    private enum Fixture: Error { case unavailable }

    /// Moving bars, and a tone if asked for.
    private func clip(
        _ codec: AVVideoCodecType, size: CGSize, seconds: Int, sound: Bool,
        turn: CGAffineTransform = .identity, hdr: Bool = false
    ) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        files.append(url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ]
        if hdr {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
            ]
        } else {
            // As a film from the web is made: a keyframe now and then.
            settings[AVVideoCompressionPropertiesKey] = [AVVideoMaxKeyFrameIntervalKey: 45]
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Fixture.unavailable }
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        picture.transform = turn
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: picture, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(picture)
        let tone = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
        ])
        if sound { writer.add(tone) }
        guard writer.startWriting() else { throw Fixture.unavailable }
        writer.startSession(atSourceTime: .zero)

        // Whichever the writer has room for: it holds one back until the other
        // has caught up. Given up on once it takes nothing for a minute, however
        // long the whole of it is: a busy Mac makes a few frames a second.
        var frame = 0, second = 0, waits = 0
        while frame < seconds * 30 || (sound && second < seconds) {
            if frame < seconds * 30, picture.isReadyForMoreMediaData {
                let pool = try XCTUnwrap(adaptor.pixelBufferPool)
                var made: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
                let buffer = try XCTUnwrap(made)
                Self.draw(frame, into: buffer, deep: hdr)
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
                else { throw Fixture.unavailable }
                frame += 1
                waits = 0
                if frame == seconds * 30 { picture.markAsFinished() }
            } else if sound, second < seconds, tone.isReadyForMoreMediaData {
                XCTAssertTrue(tone.append(try Self.tone(second: second)))
                second += 1
                waits = 0
                if second == seconds { tone.markAsFinished() }
            } else {
                waits += 1
                guard waits < 12_000, writer.status == .writing else {
                    print("LIVE no clip: frame \(frame), \(String(describing: writer.error))")
                    throw Fixture.unavailable
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw Fixture.unavailable }
        return url
    }

    /// A light bar crossing a mid-grey picture, brighter at the top.
    private static func draw(_ frame: Int, into buffer: CVPixelBuffer, deep: Bool) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let step = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let bar = (frame * width / 60) % width
        guard let light = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let colour = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return }
        for y in 0..<height {
            let base = 180 - 100 * y / height
            if deep {
                let row = (light + y * step).assumingMemoryBound(to: UInt16.self)
                var value = [UInt16](repeating: UInt16(base * 4) << 6, count: 2)
                memset_pattern4(row, &value, width * 2)
                for x in bar..<min(width, bar + 60) { row[x] = 900 << 6 }
            } else {
                let row = (light + y * step).assumingMemoryBound(to: UInt8.self)
                memset(row, Int32(base), width)
                memset(row + bar, 230, min(60, width - bar))
            }
        }
        let size = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1)
        if deep {
            var value = [UInt16](repeating: 512 << 6, count: 2)
            memset_pattern4(colour, &value, size)
        } else {
            memset(colour, 128, size)
        }
    }

    private static func tone(second: Int) throws -> CMSampleBuffer {
        let frames = 48_000
        var samples = [Int16](repeating: 0, count: frames * 2)
        for i in 0..<frames {
            let value = Int16(6_000 * sin(Double(i) * 2 * .pi * 440 / 48_000))
            samples[i * 2] = value
            samples[i * 2 + 1] = value
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let size = samples.count * 2
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: size,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        let filled = try XCTUnwrap(block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: filled, offsetIntoDestination: 0, dataLength: size)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: filled, formatDescription: try XCTUnwrap(format),
            sampleCount: frames, presentationTimeStamp: CMTime(value: CMTimeValue(second * frames), timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }
}

/// One transport stream segment, taken apart.
private struct Segment {
    struct Frame {
        let pts: Double
        let dts: Double
        let isKeyframe: Bool
        let size: CGSize?
    }

    let data: Data
    private(set) var video: [Frame] = []
    /// When each frame of sound plays.
    private(set) var sound: [Double] = []
    var size: Int { data.count }

    init(_ data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        XCTAssertEqual(bytes.count % 188, 0)
        var units: [Int: [[UInt8]]] = [:]
        var counters: [Int: UInt8] = [:]
        for start in stride(from: 0, to: bytes.count, by: 188) {
            XCTAssertEqual(bytes[start], 0x47)
            let pid = Int(bytes[start + 1] & 0x1F) << 8 | Int(bytes[start + 2])
            guard pid == 0x100 || pid == 0x101 else { continue }
            let counter = bytes[start + 3] & 0x0F
            if let last = counters[pid] { XCTAssertEqual(counter, (last + 1) & 0x0F) }
            counters[pid] = counter
            let skip = bytes[start + 3] & 0x20 != 0 ? Int(bytes[start + 4]) + 1 : 0
            if bytes[start + 1] & 0x40 != 0 { units[pid, default: []].append([]) }
            guard let last = units[pid]?.indices.last else { continue }
            units[pid]?[last].append(contentsOf: bytes[(start + 4 + skip)..<(start + 188)])
        }
        sound = (units[0x101] ?? []).map { Self.time($0, 9) }
        video = (units[0x100] ?? []).map { unit in
            let nals = Self.nals(Array(unit[(9 + Int(unit[8]))...]))
            return Frame(
                pts: Self.time(unit, 9), dts: unit[7] & 0x40 != 0 ? Self.time(unit, 14) : Self.time(unit, 9),
                isKeyframe: nals.contains { $0.first.map { $0 & 0x1F == 5 } ?? false },
                size: Self.size(nals)
            )
        }
    }

    private static func time(_ b: [UInt8], _ i: Int) -> Double {
        var ticks = Int(b[i] & 0x0E) << 29
        ticks |= Int(b[i + 1]) << 22
        ticks |= Int(b[i + 2] & 0xFE) << 14
        ticks |= Int(b[i + 3]) << 7
        ticks |= Int(b[i + 4]) >> 1
        return Double(ticks) / 90_000
    }

    private static func nals(_ b: [UInt8]) -> [[UInt8]] {
        var starts: [Int] = []
        var i = 0
        while i + 3 < b.count {
            if b[i] == 0, b[i + 1] == 0, b[i + 2] == 0, b[i + 3] == 1 { starts.append(i); i += 4 } else { i += 1 }
        }
        return starts.enumerated().map { n, start in
            Array(b[(start + 4)..<(n + 1 < starts.count ? starts[n + 1] : b.count)])
        }
    }

    private static func size(_ nals: [[UInt8]]) -> CGSize? {
        guard let sps = nals.first(where: { $0.first.map { $0 & 0x1F == 7 } ?? false }),
              let pps = nals.first(where: { $0.first.map { $0 & 0x1F == 8 } ?? false }) else { return nil }
        var format: CMFormatDescription?
        sps.withUnsafeBufferPointer { s in
            pps.withUnsafeBufferPointer { p in
                guard let a = s.baseAddress, let b = p.baseAddress else { return }
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: [a, b],
                    parameterSetSizes: [s.count, p.count], nalUnitHeaderLength: 4, formatDescriptionOut: &format
                )
            }
        }
        guard let format else { return nil }
        let size = CMVideoFormatDescriptionGetDimensions(format)
        return CGSize(width: Int(size.width), height: Int(size.height))
    }
}
