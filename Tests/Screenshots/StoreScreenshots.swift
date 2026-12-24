import XCTest

/// The App Store screenshots, captured in the simulator so they do not depend on
/// owning one of every device Apple asks for.
///
/// Apple rejects a screenshot that is not the exact pixel size of the device it
/// claims to be from, and will not scale one up. `XCUIScreen.main.screenshot()`
/// captures at the simulator's real resolution, so the destination picked in
/// `.github/workflows/ios-screenshots.yml` is what decides the size:
///
///   iPhone 16 Pro Max     1320 × 2868   ("6.9-inch display", required)
///   iPad Pro 13-inch (M4) 2064 × 2752   ("13-inch display", required while
///                                        TARGETED_DEVICE_FAMILY is 1,2)
///
/// **One launch per screen, and not one tap in the whole run.** That is the
/// design, and it is not fussiness: XCUITest waits for the app under test to be
/// idle before every interaction, and the screens worth photographing are never
/// idle — a page with CSS animation, a video playing, a timer refreshing
/// fixtures. Tapping through them made two consecutive runs sit in a 25-minute
/// timeout. A screenshot needs no idle app, so the app is launched straight into
/// each screen instead (`-panura-screen`, read by `ScreenshotMode`) and
/// photographed.
///
/// Every shot is an `XCTAttachment`; the workflow pulls them out of the
/// `.xcresult` with `xcresulttool export attachments`. Names are numbered
/// because App Store Connect orders screenshots by upload order, and the first
/// two are the ones shown in search results.
final class StoreScreenshots: XCTestCase {
    /// Seconds to let a screen settle before photographing it. Generous, because
    /// the whole run is four launches and nothing else — and a screenshot of a
    /// half-drawn screen costs another 16-minute run.
    private enum Settle {
        static let plain: TimeInterval = 4
        /// A cold web view fetching a real page on a CI runner.
        static let web: TimeInterval = 16
        /// The library has to be scanned, then the player opened and the first
        /// frames decoded. The clip is fourteen seconds long, so not much more.
        static let player: TimeInterval = 9
        static let controls: TimeInterval = 9
    }

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testCaptureStoreScreenshots() throws {
        shoot("01-home", screen: "home", settle: Settle.plain)
        shoot("02-browser", screen: "web", settle: Settle.web)
        // The list of streams the page offered — detection, the reason the
        // app exists, shown as the choice it hands the user. It replaced
        // Settings, which sold nothing. Not the Videos tab: the library needs
        // the photo permission, and granting it to the simulator hung three
        // runs.
        shoot("03-found", screen: "found", settle: Settle.web)
        // No tree for the player: `debugDescription` takes an accessibility
        // snapshot, and asking a screen that is decoding video for one is the
        // same bet that cost two runs.
        shoot("04-player", screen: "player", settle: Settle.player, tree: false)
    }

    /// The player's controls and panels, held both ways and over both engines.
    /// For looking at, not for the store: their names start with "x".
    func testCapturePlayerControls() throws {
        let vlc = ["-player_engine_mode", "vlc"]
        shoot("x1-portrait", screen: "player-portrait", settle: Settle.controls, tree: false)
        shoot("x2-portrait-vlc", screen: "player-portrait", settle: Settle.controls, tree: false, extra: vlc)
        shoot("x3-landscape-vlc", screen: "player-landscape", settle: Settle.controls, tree: false, extra: vlc)
        shoot("x4-portrait-subtitles", screen: "player-portrait-subtitles", settle: Settle.controls, tree: false)
        shoot("x5-landscape-subtitles", screen: "player-landscape-subtitles", settle: Settle.controls, tree: false)
        shoot("x6-portrait-equalizer", screen: "player-portrait-equalizer", settle: Settle.controls, tree: false, extra: vlc)
        shoot("x7-portrait-playlist", screen: "player-portrait-playlist", settle: Settle.controls, tree: false)
        shoot("x8-landscape-settings", screen: "player-landscape-settings", settle: Settle.controls, tree: false)
        for name in [
            "portrait-settings", "portrait-sleep", "portrait-speed", "landscape-speed", "landscape-audio",
            "landscape-aspect", "landscape-playlist",
        ] {
            shoot("x9-" + name, screen: "player-" + name, settle: Settle.controls, tree: false, extra: vlc)
        }
        shoot(
            "x9-flat", screen: "player-landscape", settle: Settle.controls, tree: false, extra: vlc + ["-panura-flat"]
        )
    }

    /// Every page and pop-up that can be reached without a tap, in both styles.
    /// For looking at, not for the store.
    func testCapturePages() throws {
        let pages = [
            "home", "newcomer", "welcome", "address", "cast", "videos", "links", "saved", "library",
            "settings", "settings-subtitles", "settings-about", "help", "report", "clear",
        ]
        for (index, page) in pages.enumerated() {
            // The first launch of a new simulator is a slow one.
            let settle = index == 0 ? Settle.plain * 4 : Settle.plain
            shoot(String(format: "p%02d-", index + 1) + page, screen: page, settle: settle, tree: false)
        }
        shoot("p20-web", screen: "web", settle: Settle.web, tree: false)
        shoot("p21-found", screen: "found", settle: Settle.web, tree: false)
        shoot("p22-options", screen: "options", settle: Settle.web, tree: false)
        for page in ["home", "cast", "settings", "links"] {
            shoot("p3-flat-" + page, screen: page, settle: Settle.plain, tree: false, extra: ["-panura-flat"])
        }
    }

    /// The few pages somebody touches in here: a tap beside the controls stays on
    /// its page, and a swipe from the left edge goes back one. Only on pages that
    /// stand still, for the reason at the top.
    func testSwipesAndTaps() throws {
        let app = open("links")
        app.textFields.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15))
        keep("s1-links-typing")
        // Where Home has Internal Storage and Direct Links.
        for (x, y) in [(0.2, 0.2), (0.5, 0.3), (0.2, 0.45)] {
            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        }
        Thread.sleep(forTimeInterval: 1)
        keep("s2-links-tapped-beside")
        XCTAssertTrue(app.staticTexts["Direct Links"].firstMatch.isHittable, "the taps opened something else")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "a tap beside the field ends the typing")
        swipeBack(app)
        keep("s3-links-swiped-back")
        XCTAssertTrue(app.staticTexts["Panura"].firstMatch.isHittable)
        app.terminate()

        let settings = open("settings")
        keep("s4-settings")
        settings.staticTexts["Playback"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        keep("s5-settings-playback")
        swipeBack(settings)
        keep("s6-settings-swiped-back")
        XCTAssertTrue(settings.staticTexts["Settings"].firstMatch.isHittable)
        swipeBack(settings)
        XCTAssertTrue(settings.staticTexts["Panura"].firstMatch.isHittable)
        settings.terminate()

        // Opened from Home, where they have been waiting closed.
        let home = open("home")
        // By place: the page's own title has the name of its card, and is found first.
        for (page, x) in [("videos", 0.18), ("links", 0.5)] {
            home.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.52)).tap()
            Thread.sleep(forTimeInterval: 1.5)
            keep("s7-home-to-" + page)
            XCTAssertFalse(home.staticTexts["Panura"].firstMatch.isHittable, "Home's card did not open " + page)
            swipeBack(home)
            keep("s7-home-to-" + page + "-back")
            XCTAssertTrue(home.staticTexts["Panura"].firstMatch.isHittable, "still in " + page)
        }
        home.terminate()

        for page in ["library", "saved", "videos"] {
            let app = open(page)
            swipeBack(app)
            keep("s7-" + page + "-swiped-back")
            XCTAssertTrue(app.staticTexts["Panura"].firstMatch.isHittable, page)
            app.terminate()
        }

        // Last: a video keeps the Mac busy long after it is closed.
        shoot("s8-portrait", screen: "player-portrait", settle: Settle.controls * 2, tree: false)
        shoot("s8-landscape", screen: "player-landscape", settle: Settle.controls, tree: false)
        shoot("s8-landscape-vlc", screen: "player-landscape", settle: Settle.controls, tree: false,
              extra: ["-player_engine_mode", "vlc"])
    }

    /// The keyboard stays until somebody sends it away, whatever finishes loading
    /// behind the page meanwhile.
    func testTypingStays() throws {
        let app = open("links")
        app.textFields.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 30))
        for n in 1...16 {
            Thread.sleep(forTimeInterval: 5)
            guard app.keyboards.firstMatch.exists else {
                keep("t1-closed")
                return XCTFail("the keyboard closed by itself, look \(n)")
            }
        }
        keep("t1-typing")
    }

    private func open(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-panura-screenshots", "-panura-screen", screen]
        app.launch()
        Thread.sleep(forTimeInterval: Settle.plain)
        return app
    }

    private func swipeBack(_ app: XCUIApplication) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: middle)
        Thread.sleep(forTimeInterval: 1)
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Launches the app straight into one screen, waits, photographs it, and
    /// leaves it terminated so the next launch starts clean.
    private func shoot(
        _ name: String, screen: String, settle: TimeInterval, tree wantsTree: Bool = true, extra: [String] = []
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-panura-screenshots", "-panura-screen", screen] + extra
        app.launch()
        Thread.sleep(forTimeInterval: settle)

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        // Without this the attachment is discarded for a passing test, which is
        // every run the files are actually wanted from.
        shot.lifetime = .keepAlways
        add(shot)

        // The element hierarchy as XCUITest sees it — the only way to find out
        // what a SwiftUI screen exposes without a Mac in front of you, and the
        // one diagnostic that says whether a blank-looking shot is an empty
        // screen or a screen that never drew.
        if wantsTree {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree-\(name)"
            tree.lifetime = .keepAlways
            add(tree)
        }

        app.terminate()
    }
}
