import XCTest
@testable import PanuraPlayer

@MainActor
final class PlayedPictureTests: XCTestCase {
    private let size = CGSize(width: 300, height: 300)

    func testAPhotosVideoIsAskedOfPhotos() {
        var entry = ResumeEntry(
            url: "file:///var/mobile/Media/DCIM/100APPLE/IMG_0001.MOV", title: "IMG_0001.MOV",
            duration: 40, isLocal: true, thumbnailPath: "/old/kept.jpg"
        )
        guard case .first(let old) = entry.picture else { return XCTFail("not a list") }
        XCTAssertEqual(old.first, .named("IMG_0001.MOV", seconds: 40))
        entry.photoID = "photo"
        guard case .first(let new) = entry.picture else { return XCTFail("not a list") }
        XCTAssertEqual(new.prefix(2), [.library("photo"), .file("/old/kept.jpg")])
    }

    func testAStreamKeepsItsPosterThenItsFrame() {
        let entry = ResumeEntry(
            url: "https://example.com/a.m3u8", title: "A", thumbnailPath: "/x/kept.jpg",
            poster: "https://example.com/a.jpg"
        )
        XCTAssertEqual(entry.picture, .first([
            .web(URL(string: "https://example.com/a.jpg")!, nil), .file("/x/kept.jpg"),
        ]))
    }

    func testAFileOnThePhoneShowsAFrameOfItself() async throws {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
        let entry = WatchedEntry(url: clip.absoluteString, title: "Clip", isLocal: true)
        let image = await entry.picture.image(size: size)
        XCTAssertNotNil(image)
    }

    /// An update moves the app's folder, and the entry still holds the old path.
    func testAKeptFrameIsFoundAfterTheFolderMoved() async throws {
        let kept = ResumeThumbnails.directory.appendingPathComponent("moved-test.jpg")
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        try XCTUnwrap(picture.jpegData(compressionQuality: 1)).write(to: kept)
        defer { try? FileManager.default.removeItem(at: kept) }
        let entry = ResumeEntry(
            url: "https://example.com/b.m3u8", title: "B",
            thumbnailPath: "/var/mobile/Containers/Data/Application/OLD/Library/Caches/resume-thumbs/moved-test.jpg"
        )
        let image = await entry.picture.image(size: size)
        XCTAssertNotNil(image)
    }
}
