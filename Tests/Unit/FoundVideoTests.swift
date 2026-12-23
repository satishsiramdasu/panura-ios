import XCTest
@testable import PanuraPlayer

/// Which of the videos on a page is the film. Android's `FoundVideosTest`.
@MainActor
final class FoundVideoTests: XCTestCase {
    private func video(
        _ url: String, _ seconds: Double? = nil, size: String? = nil, state: StreamProbe.State = .active
    ) -> ExtractedVideo {
        ExtractedVideo(
            url: URL(string: url)!, title: "", headers: [:], probeState: state,
            probeResult: StreamProbe.Result(resolution: size, seconds: seconds)
        )
    }

    func testTheFilmComesBeforeASharperAdvert() {
        let ad = video("https://cdn.a/x9.mp4", 15, size: "3840×2160")
        let film = video("https://cdn.a/film/master.m3u8", 6000, size: "1280×720")
        XCTAssertEqual([ad, film].byQuality(), [film, ad])
        XCTAssertEqual([ad, film].extras(), [ad.id])
    }

    func testTheAddressGivesItAwayWhenTheLengthIsUnknown() {
        let preview = video("https://cdn.a/preview/12.mp4", size: "1920×1080")
        let film = video("https://cdn.a/12.mp4")
        XCTAssertEqual([preview, film].byQuality(), [film, preview])
        // Parts of other words are not a sign of anything.
        XCTAssertEqual([film, video("https://cdn.a/downloads/badger-roadshow.mp4")].extras(), [])
    }

    func testNothingIsAnExtraOnItsOwn() {
        let trailer = video("https://cdn.a/trailer.mp4", 140)
        XCTAssertEqual([trailer].extras(), [])
        XCTAssertEqual([trailer, video("https://cdn.a/teaser.mp4", 100)].extras(), [])
        // Long, so not an advert, whatever the folder is called.
        XCTAssertEqual([video("https://cdn.a/promo/ep1.mp4", 1500), video("https://cdn.a/ep2.mp4", 1500)].extras(), [])
    }

    func testEpisodesOfOneLengthStayByQuality() {
        let low = video("https://cdn.a/1.mp4", 1200, size: "640×360")
        let high = video("https://cdn.a/2.mp4", 1300, size: "1920×1080")
        let dead = video("https://cdn.a/3.mp4", 1300, size: "3840×2160", state: .inactive)
        XCTAssertEqual([dead, low, high].byQuality(), [high, low, dead])
    }

    /// Rows do not move under a finger; what turns up later goes to the end.
    func testATouchedListKeepsItsOrder() {
        let first = video("https://cdn.a/1.mp4"), second = video("https://cdn.a/2.mp4"), new = video("https://cdn.a/3.mp4")
        XCTAssertEqual([new, second, first].keeping([first.id, second.id]), [first, second, new])
    }

    /// Two from one page carry its title; the second is told apart, and neither
    /// starts by itself.
    func testQueueingFromAPage() {
        let flow = CastFlow.shared
        flow.clearQueue()
        defer { flow.clearQueue() }
        flow.lineUp(MediaItem(title: "Film", url: URL(string: "https://cdn.a/1.mp4")!))
        flow.lineUp(MediaItem(title: "Film", url: URL(string: "https://cdn.a/2.mp4")!))
        XCTAssertEqual(flow.queue.map(\.title), ["Film", "Film (2)"])
        XCTAssertEqual(flow.queue.map { $0.streamURL?.lastPathComponent }, ["1.mp4", "2.mp4"])
        XCTAssertNil(flow.nowPlaying)
    }
}
