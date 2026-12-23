import AVFoundation
import XCTest
@testable import PanuraPlayer

/// Zoomed, subtitles stay on the screen instead of leaving it with the picture;
/// and the look and the position chosen for them reach the player.
@MainActor
final class ZoomedSubtitleTests: XCTestCase {
    private let line = "Still on the screen"
    private var surface: UIView?
    private var files: [URL] = []

    private let settings = ["subtitle_color", "subtitle_background", "subtitle_outline", "subtitle_bold", "subtitle_font", SubtitlePosition.key]

    override func setUp() async throws {
        settings.forEach(UserDefaults.standard.removeObject)
    }

    override func tearDown() async throws {
        settings.forEach(UserDefaults.standard.removeObject)
        surface?.removeFromSuperview()
        files.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// About the views, not the words: in the simulator libVLC makes the view its
    /// subtitles go in, but never draws any text there, in a plain player either.
    func testVLCZoomsThePictureOnly() async throws {
        let model = VLCPlayerModel()
        defer { model.stop() }
        let container = try XCTUnwrap(show(model.makeVideoView()) as? VLCVideoContainerView)
        model.start(item: MediaItem(title: "Clip", url: try clip(), isLocal: true), into: container)
        func subtitles() -> UIView? { container.subviews.last?.subviews.first(where: VLCVideoContainerView.isSubtitles) }
        func drawnPicture() -> UIView? { container.subviews.last?.subviews.first { !VLCVideoContainerView.isSubtitles($0) } }
        await until(40) { subtitles() != nil && abs((drawnPicture()?.bounds.width ?? 0) - 400) < 1 }

        let text = try XCTUnwrap(subtitles(), "libVLC's views: \(tree(container))")
        let picture = try XCTUnwrap(drawnPicture(), "libVLC's views: \(tree(container))")
        let before = picture.convert(picture.bounds, to: container)
        model.placePicture(zoom: 3, pan: CGSize(width: 40, height: -30))
        let after = picture.convert(picture.bounds, to: container)
        XCTAssertEqual(after.width, before.width * 3, accuracy: 1)
        XCTAssertEqual(after.midX, container.bounds.midX + 40, accuracy: 1)
        XCTAssertEqual(after.midY, container.bounds.midY - 30, accuracy: 1)
        XCTAssertEqual(text.convert(text.bounds, to: container), container.bounds)

        // Turning the screen lays the picture out again; the zoom holds.
        container.frame = CGRect(x: 0, y: 0, width: 300, height: 500)
        await until(5) { abs(picture.convert(picture.bounds, to: container).width - 900) < 3 }
        XCTAssertEqual(picture.convert(picture.bounds, to: container).width, 900, accuracy: 3)
        XCTAssertEqual(text.convert(text.bounds, to: container), container.bounds)

        model.placePicture(zoom: 1, pan: .zero)
        await until(2) { abs(picture.convert(picture.bounds, to: container).width - 300) < 3 }
        XCTAssertEqual(picture.convert(picture.bounds, to: container).width, 300, accuracy: 3)

        // Closed while zoomed: libVLC ends the app over a view that is not its own.
        model.placePicture(zoom: 2, pan: .zero)
        model.stop()
        await until(10) { container.subviews.isEmpty }
        XCTAssertTrue(container.subviews.isEmpty, "still there: \(tree(container))")
        XCTAssertNil(picture.superview)
    }

    func testVLCTakesTheChosenLookAndPositionWhilePlaying() async throws {
        let defaults = UserDefaults.standard
        XCTAssertEqual(VLCPlayerModel.rendererOptions(), [], "the default look needs no player of its own")
        defaults.set(0x00FFFF, forKey: "subtitle_color")
        XCTAssertEqual(VLCPlayerModel.rendererOptions(), ["--freetype-color=65535"])

        let model = VLCPlayerModel()
        defer { model.stop() }
        let container = try XCTUnwrap(show(model.makeVideoView()) as? VLCVideoContainerView)
        model.start(item: MediaItem(title: "Clip", url: try clip(), isLocal: true), into: container)
        await until(40) { model.elapsedSeconds > 0.3 }
        let file = temporary("srt")
        try "1\n00:00:00,000 --> 00:00:30,000\n\(line)\n".write(to: file, atomically: true, encoding: .utf8)
        model.addSubtitle(file: file)
        func selected() -> Bool { model.player.textTracks.contains(where: \.isSelected) }
        await until(20) { selected() && model.elapsedSeconds > 3 }
        XCTAssertTrue(selected(), "the subtitle file was not taken")

        // Changed while playing: another player, the same place, track and zoom.
        model.placePicture(zoom: 2, pan: .zero)
        let first = model.player
        let place = model.elapsedSeconds
        defaults.set(0xFFFF00, forKey: "subtitle_color")
        defaults.set(true, forKey: "subtitle_background")
        XCTAssertEqual(VLCPlayerModel.rendererOptions(), ["--freetype-color=16776960", "--freetype-background-opacity=255"])
        model.subtitleStyleChanged()
        XCTAssertFalse(model.player === first)
        await until(20) { selected() && Double(model.player.time.intValue) / 1000 > place }
        XCTAssertTrue(selected(), "the subtitles were lost with the first player")
        XCTAssertGreaterThan(Double(model.player.time.intValue) / 1000, place, "it started over")
        XCTAssertNil(model.failure)

        func subtitles() -> UIView? { container.subviews.last?.subviews.first(where: VLCVideoContainerView.isSubtitles) }
        func width() -> CGFloat {
            var view = container.subviews.last?.subviews.first { !VLCVideoContainerView.isSubtitles($0) }
            while let inner = view?.subviews.first { view = inner }
            return view.map { $0.convert($0.bounds, to: container).width } ?? 0
        }
        await until(10) { container.subviews.count == 1 && abs(width() - 800) < 3 }
        XCTAssertEqual(container.subviews.count, 1, "the first player's views: \(tree(container))")
        XCTAssertEqual(width(), 800, accuracy: 3, "the zoom was lost: \(tree(container))")
        let text = try XCTUnwrap(subtitles(), "libVLC's views: \(tree(container))")
        let before = text.convert(text.bounds, to: container).minY
        defaults.set(SubtitlePosition.standard + 20, forKey: SubtitlePosition.key)
        model.subtitleStyleChanged()
        let after = text.convert(text.bounds, to: container).minY
        XCTAssertEqual(before - after, container.bounds.height * 0.2, accuracy: 1)
    }

    func testApplePlayerHandsItsSubtitlesOverWhileZoomed() async throws {
        let model = AVPlayerModel()
        defer { model.stop() }
        let film = try await subtitledClip()
        model.start(item: MediaItem(title: "Clip", url: film, isLocal: true), into: show(model.makeVideoView()))
        await until(20) { !model.subtitleTracks.isEmpty || model.failure != nil }
        XCTAssertNil(model.failure)
        let track = try XCTUnwrap(model.subtitleTracks.first, "the clip's subtitles were not found")
        model.selectSubtitle(track.id)
        await until(10) { model.elapsedSeconds > 1 }
        XCTAssertNil(model.overlaySubtitle, "drawn twice at normal size")

        model.placePicture(zoom: 2, pan: .zero)
        await until(5) { model.overlaySubtitle != nil }
        XCTAssertEqual(model.overlaySubtitle, line)

        model.placePicture(zoom: 1, pan: .zero)
        XCTAssertNil(model.overlaySubtitle)

        UserDefaults.standard.set(40, forKey: SubtitlePosition.key)
        model.subtitleStyleChanged()
        XCTAssertEqual(model.overlaySubtitle, line, "moved subtitles are drawn over the picture")
    }

    /// A wide video on an upright screen, cropped and then pinched out: its
    /// sides come back, instead of the cut piece getting smaller.
    func testCropKeepsTheWholePictureInBothEngines() async throws {
        let upright = CGRect(x: 0, y: 0, width: 225, height: 400)
        let apple = AVPlayerModel()
        defer { apple.stop() }
        let view = try XCTUnwrap(show(apple.makeVideoView()) as? PlayerLayerView)
        view.frame = upright
        apple.start(item: MediaItem(title: "Clip", url: try clip(), isLocal: true), into: view)
        await until(20) { apple.videoSize.height > 0 || apple.failure != nil }
        let shape = apple.videoSize.width / apple.videoSize.height
        XCTAssertGreaterThan(shape, 1, "the clip is wide")
        func shown() -> CGRect { view.playerLayer.convert(view.playerLayer.videoRect, to: view.layer) }
        apple.setAspect(.fill)
        await until(5) { abs(shown().width - 400 * shape) < 2 }
        XCTAssertEqual(shown().width, 400 * shape, accuracy: 2)
        XCTAssertEqual(shown().height, 400, accuracy: 2)
        XCTAssertEqual(shown().midX, view.bounds.midX, accuracy: 1)

        // On its side, still covering, and back to all of it in Best fit.
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        await until(5) { abs(shown().height - 400 / shape) < 2 }
        XCTAssertEqual(shown().height, 400 / shape, accuracy: 2)
        view.frame = upright
        apple.setAspect(.fit)
        await until(5) { abs(shown().width - 225) < 2 }
        XCTAssertEqual(shown().width, 225, accuracy: 2)
        XCTAssertEqual(view.playerLayer.frame, view.bounds)
        apple.stop()
        view.removeFromSuperview()

        let vlc = VLCPlayerModel()
        defer { vlc.stop() }
        let container = try XCTUnwrap(show(vlc.makeVideoView()) as? VLCVideoContainerView)
        container.frame = upright
        vlc.start(item: MediaItem(title: "Clip", url: try clip(), isLocal: true), into: container)
        func drawn() -> CGRect {
            var inner = container.subviews.last?.subviews.first { !VLCVideoContainerView.isSubtitles($0) }
            while let next = inner?.subviews.first { inner = next }
            return inner.map { $0.convert($0.bounds, to: container) } ?? .zero
        }
        await until(40) { drawn().width > 1 && vlc.elapsedSeconds > 0.3 }
        vlc.setAspect(.fill)
        await until(10) { abs(drawn().width - 400 * shape) < 4 }
        XCTAssertEqual(drawn().width, 400 * shape, accuracy: 4, "libVLC's views: \(tree(container))")
        vlc.placePicture(zoom: 0.5, pan: .zero)
        XCTAssertEqual(drawn().width, 200 * shape, accuracy: 4)
    }

    // MARK: helpers

    private func show(_ view: UIView) -> UIView {
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 225)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first?
            .addSubview(view)
        surface = view
        return view
    }

    private func until(_ seconds: Double, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    private func tree(_ view: UIView) -> String {
        let children = view.subviews.map(tree).joined(separator: ", ")
        return "\(type(of: view))" + (children.isEmpty ? "" : "[\(children)]")
    }

    private func clip() throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
    }

    private func temporary(_ type: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(type)")
        files.append(url)
        return url
    }

    /// The clip with a subtitle track inside, one line from start to end.
    private func subtitledClip() async throws -> URL {
        let source = AVURLAsset(url: try clip())
        let videoTracks = try await source.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(videoTracks.first)
        let formats = try await video.load(.formatDescriptions)
        let duration = try await source.load(.duration)

        let reader = try AVAssetReader(asset: source)
        let frames = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(frames)

        let url = temporary("mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formats.first)
        let format = try textFormat()
        let words = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil, sourceFormatHint: format)
        words.languageCode = "eng"
        words.extendedLanguageTag = "en"
        writer.add(picture)
        writer.add(words)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)

        XCTAssertTrue(words.append(try textSample(line, format: format, duration: duration)))
        words.markAsFinished()
        XCTAssertTrue(reader.startReading())
        while let frame = frames.copyNextSampleBuffer() {
            while !picture.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            picture.append(frame)
        }
        picture.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    private func textFormat() throws -> CMFormatDescription {
        let clear: [CFString: Any] = [
            kCMTextFormatDescriptionColor_Red: 0, kCMTextFormatDescriptionColor_Green: 0,
            kCMTextFormatDescriptionColor_Blue: 0, kCMTextFormatDescriptionColor_Alpha: 0,
        ]
        let white: [CFString: Any] = [
            kCMTextFormatDescriptionColor_Red: 255, kCMTextFormatDescriptionColor_Green: 255,
            kCMTextFormatDescriptionColor_Blue: 255, kCMTextFormatDescriptionColor_Alpha: 255,
        ]
        let extensions: [CFString: Any] = [
            kCMTextFormatDescriptionExtension_DisplayFlags: 0,
            kCMTextFormatDescriptionExtension_BackgroundColor: clear,
            kCMTextFormatDescriptionExtension_DefaultTextBox: [
                kCMTextFormatDescriptionRect_Top: 0, kCMTextFormatDescriptionRect_Left: 0,
                kCMTextFormatDescriptionRect_Bottom: 0, kCMTextFormatDescriptionRect_Right: 0,
            ] as [CFString: Any],
            kCMTextFormatDescriptionExtension_DefaultStyle: [
                kCMTextFormatDescriptionStyle_StartChar: 0, kCMTextFormatDescriptionStyle_EndChar: 0,
                kCMTextFormatDescriptionStyle_Font: 1, kCMTextFormatDescriptionStyle_FontFace: 0,
                kCMTextFormatDescriptionStyle_ForegroundColor: white,
                kCMTextFormatDescriptionStyle_FontSize: 24,
            ] as [CFString: Any],
            kCMTextFormatDescriptionExtension_HorizontalJustification: 1,
            kCMTextFormatDescriptionExtension_VerticalJustification: -1,
            kCMTextFormatDescriptionExtension_FontTable: ["1": "Sans-Serif"],
        ]
        var format: CMFormatDescription?
        let status = CMFormatDescriptionCreate(
            allocator: nil, mediaType: kCMMediaType_Subtitle, mediaSubType: kCMSubtitleFormatType_3GText,
            extensions: extensions as CFDictionary, formatDescriptionOut: &format
        )
        XCTAssertEqual(status, noErr)
        return try XCTUnwrap(format)
    }

    /// A 3GPP text sample: the length in two bytes, then the text.
    private func textSample(
        _ text: String, format: CMFormatDescription, duration: CMTime
    ) throws -> CMSampleBuffer {
        let words = Array(text.utf8)
        let bytes = [UInt8(words.count >> 8), UInt8(words.count & 0xFF)] + words
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        let data = try XCTUnwrap(block)
        CMBlockBufferReplaceDataBytes(
            with: bytes, blockBuffer: data, offsetIntoDestination: 0, dataLength: bytes.count
        )
        var timing = CMSampleTimingInfo(
            duration: duration, presentationTimeStamp: .zero, decodeTimeStamp: .invalid
        )
        var size = bytes.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: data, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }
}
