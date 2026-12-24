import Photos
import SwiftUI
import XCTest
@testable import PanuraPlayer

/// The player's comings and goings, in the running app: from one engine to the
/// other, and back to a phone held upright.
@MainActor
final class PlaybackSessionTests: XCTestCase {
    private let session = PlaybackSession.shared

    override func setUp() async throws {
        // A new simulator opens on the welcome, and nothing opens over a pop-up.
        UserDefaults.standard.set(true, forKey: "welcome_read")
        try await wait("the app to be in front", 20) { AppWindow.current?.rootViewController != nil }
        if let top = AppWindow.current?.rootViewController?.presentedViewController {
            await withCheckedContinuation { done in top.dismiss(animated: false) { done.resume() } }
        }
        try await Task.sleep(nanoseconds: 500_000_000)
    }

    override func tearDown() async throws {
        session.stop()
        try await wait("the player to close", 10) {
            AppWindow.current?.rootViewController?.presentedViewController == nil
        }
        BrowsingStore.shared.clearWatching()
    }

    private func wait(_ what: String, _ seconds: Double, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else { return XCTFail("Waited \(Int(seconds)) s for \(what)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// The Apple player gives up on it, VLC takes over, and the player stays open.
    func testVLCTakesOverWithoutThePlayerClosing() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-film.mp4")
        try Data(repeating: 0x20, count: 4096).write(to: file)
        session.play(MediaItem(title: "Not a film", url: file, isLocal: true))
        try await wait("the Apple player", 10) { session.apple != nil }
        let first = session.videoView
        try await wait("VLC to take over", 30) { session.vlc != nil }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertNotNil(session.presented, "the player closed itself")
        XCTAssertNil(session.apple)
        XCTAssertNotNil(session.vlc)
        XCTAssertNotNil(session.videoView)
        XCTAssertFalse(session.videoView === first, "VLC was given the Apple player's view")
    }

    /// Opened out of a search and turned to landscape: closing leaves the app
    /// upright, whole, and without its keyboard.
    func testClosingInLandscapeLeavesTheAppUpright() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
        Shell.shared.open(.videos)
        defer { Shell.shared.open(.home) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let window = try XCTUnwrap(AppWindow.current)
        // The search may not be there without a library to search.
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        window.rootViewController?.view.addSubview(field)
        defer { field.removeFromSuperview() }
        XCTAssertTrue(field.becomeFirstResponder())

        session.play(MediaItem(title: "Clip", url: url, isLocal: true))
        try await wait("the clip to play", 30) { session.apple?.isPlaying == true || session.vlc?.isPlaying == true }
        // A wide clip turns the phone by itself; where it has not, the button does.
        for _ in 0..<60 where window.bounds.width < window.bounds.height {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if window.bounds.width < window.bounds.height { OrientationManager.rotate() }
        try await wait("landscape", 10) { window.bounds.width > window.bounds.height }
        try await Task.sleep(nanoseconds: 600_000_000)

        await OrientationManager.turnBack()
        session.stop()
        try await wait("the player to close", 10) { window.rootViewController?.presentedViewController == nil }
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(window.windowScene?.interfaceOrientation, .portrait)
        XCTAssertGreaterThan(window.bounds.height, window.bounds.width)
        XCTAssertEqual(window.rootViewController?.view.bounds.size, window.bounds.size)
        XCTAssertFalse(field.isFirstResponder, "the keyboard came back")
    }

    /// Every page answers a swipe from the edge, the ones that stay alive while
    /// they are closed as well, and Home and the browser leave it alone.
    func testASwipeGoesBackFromEveryPage() async throws {
        let shell = Shell.shared
        func settle() async throws { try await Task.sleep(nanoseconds: 700_000_000) }
        shell.open(.home)
        try await settle()
        XCTAssertNil(BackSwipe.action, "Home has nowhere to go back to")
        let root = try XCTUnwrap(AppWindow.current?.rootViewController?.view)
        let swipes = (root.gestureRecognizers ?? []).compactMap { $0 as? UIScreenEdgePanGestureRecognizer }
        XCTAssertEqual(swipes.filter(\.isEnabled).count, 1, "one swipe for the whole pile")

        for (place, isOpen) in [
            (Shell.Place.videos, { shell.section == .videos }), (.links, { shell.links }), (.saved, { shell.saved }),
            (.library(.history), { shell.library != nil }), (.settings(nil), { shell.settings != nil }),
        ] as [(Shell.Place, () -> Bool)] {
            shell.open(place)
            try await settle()
            XCTAssertTrue(isOpen(), "\(place) did not open")
            try XCTUnwrap(BackSwipe.action, "\(place) has no way back")()
            try await settle()
            XCTAssertFalse(isOpen(), "\(place) is still open")
            XCTAssertEqual(shell.section, .home)
        }

        // A page over a page: one step at a time.
        shell.open(.links)
        shell.open(.settings(.playback))
        try await settle()
        try XCTUnwrap(BackSwipe.action)()
        try await settle()
        if shell.settings != nil {
            try XCTUnwrap(BackSwipe.action)()
            try await settle()
        }
        XCTAssertNil(shell.settings)
        XCTAssertTrue(shell.links)
        try XCTUnwrap(BackSwipe.action)()
        XCTAssertFalse(shell.links)
        shell.open(.browser)
        try await settle()
        XCTAssertNil(BackSwipe.action, "the browser's own swipe")
        shell.open(.home)
    }

    /// A video of the library is the same one wherever Photos keeps it.
    func testALibraryVideoKeepsItsPlaceWhenItsFileMoves() throws {
        let store = BrowsingStore.shared
        let old = URL(fileURLWithPath: "/var/mobile/Media/DCIM/100APPLE/IMG_0001.MOV")
        let new = URL(fileURLWithPath: "/var/mobile/Media/PhotoData/Mutations/IMG_0001.MOV")
        store.beginWatching(.library("one", title: "IMG_0001.MOV", url: old))
        ResumePosition.save(40, for: old.absoluteString)
        store.beginWatching(.library("one", title: "IMG_0001.MOV", url: new))
        let cards = store.resumes.filter { $0.title == "IMG_0001.MOV" }
        XCTAssertEqual(cards.map(\.url), [new.absoluteString])
        XCTAssertEqual(ResumePosition.seconds(new.absoluteString), 40)
        XCTAssertEqual(ResumePosition.seconds(old.absoluteString), 0)
        XCTAssertEqual(cards.first?.mediaItem.photoID, "one")
        // One saved before identifiers were kept is known by where its file is.
        XCTAssertTrue(LocalVideosModel.isLibrary(MediaItem(title: "a", url: old, isLocal: true)))
        XCTAssertFalse(LocalVideosModel.isLibrary(
            MediaItem(title: "a", url: URL(fileURLWithPath: "/var/mobile/Documents/a.mp4"), isLocal: true)
        ))
    }

    func testTheStartPageIsNoPageToGoBackTo() {
        for address in [
            "https://www.google.com/", "https://www.google.com", "https://www.google.com/?gws_rd=ssl",
            "https://google.co.in/?zx=1", "https://www.google.com/webhp?hl=en",
        ] { XCTAssertTrue(WebViewContainer.isStartPage(URL(string: address)!), address) }
        for address in [
            "https://www.google.com/search?q=film", "https://maps.google.com/", "https://example.com/",
            "https://notgoogle.com/",
        ] { XCTAssertFalse(WebViewContainer.isStartPage(URL(string: address)!), address) }
    }

    /// For looking at: picked and not, over the brightest frame there is.
    func testPictureOfASelection() throws {
        let bright = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { page in
            UIColor.white.setFill()
            page.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            UIColor.systemYellow.setFill()
            page.fill(CGRect(x: 100, y: 40, width: 120, height: 120))
        }
        let video = LocalVideoAsset(id: "a", title: "IMG_0001.MOV", asset: PHAsset(), thumbnail: bright)
        let view = VStack(spacing: 16) {
            ForEach([false, true], id: \.self) { picked in
                HStack(spacing: 12) {
                    VideoCell(item: video, title: video.title, selected: picked, selecting: true)
                    VideoCell(item: video, title: video.title, selected: !picked, selecting: true)
                }
                VideoRow(item: video, title: video.title, selected: picked, selecting: true)
            }
            HStack(spacing: 12) {
                ForEach(["file_open", "house"], id: \.self) { icon in
                    FloatingBarGlyph(icon: icon, own: icon == "file_open")
                        .background(Color.white.opacity(0.1), in: Circle())
                }
            }
        }
        .padding(16)
        .frame(width: 390)
        .background(PanuraTheme.background)
        .foregroundStyle(PanuraTheme.onSurface)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let shot = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        shot.name = "selection"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
