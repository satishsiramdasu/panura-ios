import XCTest
@testable import PanuraPlayer

/// Reading a show out of names, and going on to its next episode. The names
/// and the answers are Android's `EpisodesTest` and `ShowsTest`: both apps read
/// the same playlists.
@MainActor
final class EpisodeTests: XCTestCase {
    private func read(_ name: String) -> String? {
        EpisodeName(name).map { "\($0.show)|\($0.season.map(String.init) ?? "-")|\($0.number)|\($0.name)" }
    }

    func testReadsTheNamesPeopleGiveEpisodes() {
        let names = [
            "Caminandes - S01E03 - Llamigos.mkv": "Caminandes|1|3|Llamigos",
            "The.Long.Show.S02E11.1080p.WEB-DL.x264-GRP.mkv": "The Long Show|2|11|",
            "The.Long.Show.S02E11.The.Way.Back.720p.HDTV.mkv": "The Long Show|2|11|The Way Back",
            "Pocoyo 1x04": "Pocoyo|1|4|",
            "Some Drama Season 3 Episode 7": "Some Drama|3|7|",
            "Some Drama Episode 12: Home": "Some Drama|-|12|Home",
            "[Group] Blue Sky - 03 [1080p][ABCD1234].mkv": "Blue Sky|-|3|",
            "S01E02 - Pilot.mp4": "|1|2|Pilot",
            "EN: Some Drama (2019) S01 E01": "EN: Some Drama (2019)|1|1|",
        ]
        for (name, expected) in names { XCTAssertEqual(read(name), expected, name) }
    }

    func testLeavesFilmsAndChannelsAlone() {
        for name in [
            "Big Buck Bunny (2008) 1080p.mp4", "Blade Runner - 2049.mkv", "Sintel.mp4", "Channel 4 HD",
            "Film 1920x1080.mp4", "Ocean's 11", "Sports 24x7", "Film.2012.HEVC.mkv",
        ] { XCTAssertNil(read(name), name) }
    }

    private func queue(_ picked: String, _ names: String...) -> ShowQueue? {
        Episodes.queue(
            names, picked: picked, place: "folder", fallback: "Folder",
            url: { "http://x/" + $0 }, title: { $0 }
        )
    }

    func testOrdersAShowAndLeavesTheRestOut() throws {
        let show = try XCTUnwrap(queue(
            "Show S01E10.mkv",
            "Show S01E10.mkv", "show.s01e02.mkv", "Sintel.mp4", "Show S02E01.mkv", "Other S01E11.mkv",
            "Show (2019) S01E11.mkv"
        ))
        XCTAssertEqual(show.episodes.map(\.url), [
            "http://x/show.s01e02.mkv", "http://x/Show S01E10.mkv", "http://x/Show (2019) S01E11.mkv",
            "http://x/Show S02E01.mkv",
        ])
        XCTAssertEqual(show.after("http://x/Show S01E10.mkv")?.title, "Show \u{00b7} S1 E11")
        XCTAssertEqual(show.episodes.last?.place, "Season 2, episode 1")
        XCTAssertNil(show.after("http://x/Show S02E01.mkv"))
    }

    func testOnlyShowsAreShows() throws {
        XCTAssertNil(queue("Sintel.mp4", "Sintel.mp4", "Big Buck Bunny.mp4"))
        XCTAssertNil(queue("Show S01E01.mkv", "Show S01E01.mkv", "Sintel.mp4"))
        // Files that start at the number take the folder's name.
        XCTAssertEqual(
            queue("S01E01.mkv", "S01E01.mkv", "S01E02.mkv")?.episodes.last?.title, "Folder \u{00b7} S1 E2"
        )
        // Of two copies, the one that was picked.
        let copies = try XCTUnwrap(
            queue("Show S01E02 4K.mkv", "Show S01E01.mkv", "Show S01E02.mkv", "Show S01E02 4K.mkv")
        )
        XCTAssertEqual(copies.index(of: "http://x/Show S01E02 4K.mkv"), 1)
        XCTAssertEqual(copies.episodes.count, 2)
    }

    func testEpisodesWatchedBeforeShowsWereKeptShareACard() {
        let old = "Caminandes (2013) [English] \u{00b7} S03 E03"
        XCTAssertEqual(
            Episodes.card(show: nil, title: old),
            Episodes.card(show: nil, title: "Caminandes (2013) [English] \u{00b7} S03 E02")
        )
        let now = Episodes.title(show: "Caminandes (2013) [English]", season: 3, number: 4, name: "Llamigos")
        XCTAssertEqual(Episodes.card(show: nil, title: old), Episodes.card(show: "iptv:1:7", title: now))
        XCTAssertEqual(Episodes.card(show: "folder|", title: "S10 E19"), "folder|")
        XCTAssertNil(Episodes.card(show: nil, title: "S10 E19"))
        XCTAssertNil(Episodes.card(show: nil, title: "Sintel (2010) [English]"))
    }

    func testASeriesRunsOnIntoItsNextSeason() throws {
        func episode(_ number: Int, _ season: Int, _ title: String) throws -> XtreamEpisode {
            XtreamEpisode(
                id: "\(season)\(number)", number: number, title: title,
                url: try XCTUnwrap(URL(string: "http://p/\(season)/\(number).mkv")), still: nil, plot: nil
            )
        }
        let show = Shows.queue(
            XtreamSeries(id: "7", name: "Caminandes", cover: URL(string: "http://p/c.jpg"), group: nil, plot: nil),
            seasons: [
                XtreamSeason(number: 2, episodes: [try episode(1, 2, "Caminandes - S02E01 - Winter")]),
                XtreamSeason(number: 1, episodes: [try episode(1, 1, "Episode 1"), try episode(2, 1, "Gran Dillama")]),
            ],
            source: "source"
        )
        XCTAssertEqual(show.episodes.map(\.title), [
            "Caminandes \u{00b7} S1 E1", "Caminandes \u{00b7} S1 E2 \u{00b7} Gran Dillama",
            "Caminandes \u{00b7} S2 E1 \u{00b7} Winter",
        ])
        XCTAssertEqual(show.after("http://p/1/2.mkv")?.name, "Winter")
        XCTAssertNil(show.after("http://p/2/1.mkv"))
        XCTAssertEqual(show.episodes.first?.art, "http://p/c.jpg")
    }

    func testAPlaylistsLooseEpisodesMakeAShow() throws {
        func channel(_ name: String, _ id: String) throws -> M3UChannel {
            M3UChannel(name: name, url: try XCTUnwrap(URL(string: "http://p/" + id)), group: nil, logo: nil)
        }
        let listed = [
            try channel("Show S01 E02", "2"), try channel("News HD", "n"),
            try channel("Show S01 E01", "1"), try channel("Other S01 E03", "o"),
        ]
        XCTAssertEqual(
            Shows.queue(channel: listed[2], in: listed, source: "s")?.episodes.map(\.url), ["http://p/1", "http://p/2"]
        )
        XCTAssertNil(Shows.queue(channel: listed[1], in: listed, source: "s"))
    }

    // MARK: what is remembered

    private func show(_ scheme: String, _ key: String) -> ShowQueue {
        ShowQueue(key: key, name: "Show", episodes: (1...3).map { (number: Int) in
            ShowEpisode(
                url: "\(scheme)://test.invalid/\(key)/\(number)",
                title: Episodes.title(show: "Show \(key)", season: 1, number: number, name: ""),
                season: 1, number: number
            )
        })
    }

    func testAShowIsRememberedOnceWatchedAndASignInNeverIs() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let queues = ShowQueues(folder: folder)
        queues.offer(show("http", "watched"))
        queues.offer(show("http", "looked at"))
        queues.offer(show("smb", "server"))
        XCTAssertNotNil(queues.queue(for: "smb://test.invalid/server/1"))
        queues.keep("watched")
        queues.keep("server")

        let later = ShowQueues(folder: folder)
        XCTAssertEqual(later.queue(for: "http://test.invalid/watched/2")?.key, "watched")
        XCTAssertNil(later.queue(for: "http://test.invalid/looked at/2"))
        XCTAssertNil(later.queue(for: "smb://test.invalid/server/1"))
    }

    func testAnEpisodeSeenToItsEndPutsTheNextOneOnHome() throws {
        let store = BrowsingStore.shared
        let key = "home" + UUID().uuidString
        let queue = show("http", key)
        ShowQueues.shared.offer(queue)
        func cards() -> [ResumeEntry] { store.continueWatching.filter { $0.url.contains(key) } }
        func clear() { for entry in cards() { store.removeCard(entry) } }
        defer { clear() }
        func item(_ index: Int) throws -> MediaItem {
            MediaItem(title: queue.episodes[index].title, url: try XCTUnwrap(URL(string: queue.episodes[index].url)))
        }

        // The first half-way, the second to its end: one card, for the third.
        store.beginWatching(try item(0))
        store.updateWatching(url: try item(0).url, position: 500, duration: 1000)
        store.beginWatching(try item(1))
        store.updateWatching(url: try item(1).url, position: 500, duration: 1000)
        XCTAssertEqual(cards().map(\.url), [queue.episodes[1].url])
        XCTAssertEqual(cards().first?.isUpNext, false)
        store.updateWatching(url: try item(1).url, position: 999, duration: 1000)
        XCTAssertEqual(cards().map(\.url), [queue.episodes[2].url])
        XCTAssertEqual(cards().first?.isUpNext, true)

        // Opened but it would not play: still offered.
        store.beginWatching(try item(2))
        store.discardUnplayed(url: try item(2).url)
        XCTAssertEqual(cards().map(\.url), [queue.episodes[2].url])

        // Seen too, and nothing after it: the show is off Home, and the first
        // episode left half-way does not come back.
        store.updateWatching(url: try item(2).url, position: 999, duration: 1000)
        XCTAssertEqual(cards(), [])

        // Taken off by hand: all of it.
        store.beginWatching(try item(0))
        store.updateWatching(url: try item(0).url, position: 400, duration: 1000)
        XCTAssertEqual(cards().map(\.url), [queue.episodes[0].url])
        clear()
        XCTAssertEqual(cards(), [])
    }

    func testAPlayedEpisodeKnowsItsShow() async throws {
        let queue = show("http", "played")
        let item = MediaItem(
            title: "Second", url: try XCTUnwrap(URL(string: queue.episodes[1].url)), headers: ["Referer": "http://r/"]
        )
        let playlist = try XCTUnwrap(PlayerPlaylist(show: queue, playing: item))
        XCTAssertEqual(playlist.queue.index, 1)
        XCTAssertEqual(playlist.row(2).title, "S1 E3")
        let next = await playlist.load(2)
        XCTAssertEqual(next?.url.absoluteString, queue.episodes[2].url)
        XCTAssertEqual(next?.headers, item.headers)
        let film = MediaItem(title: "Film", url: try XCTUnwrap(URL(string: "http://test.invalid/film")))
        XCTAssertNil(PlayerPlaylist(show: queue, playing: film))
    }

    // MARK: the end of a video

    /// Plays the demo clip's last seconds; both engines have to say it ended,
    /// and stop saying so when it is played again.
    private func playsToItsEnd<Model: PlayerEngine>(_ model: Model) async throws {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
        let view = model.makeVideoView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 225)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first?
            .addSubview(view)
        defer {
            model.stop()
            view.removeFromSuperview()
            BrowsingStore.shared.removeWatching(url: clip.absoluteString)
        }
        func until(_ seconds: Double, _ done: () -> Bool) async {
            let end = Date().addingTimeInterval(seconds)
            while !done(), Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        model.start(item: MediaItem(title: "Clip", url: clip, isLocal: true), into: view)
        await until(40) { model.isPlaying && model.totalSeconds > 0 && model.elapsedSeconds > 0.3 }
        XCTAssertGreaterThan(model.totalSeconds, 0)
        XCTAssertFalse(model.hasEnded)
        model.seek(to: Float(max(0, 1 - 2 / model.totalSeconds)))
        await until(40) { model.hasEnded }
        XCTAssertTrue(model.hasEnded)

        model.replay()
        if model is VLCPlayerModel {
            // libVLC still has the end of the last playing to say.
            XCTAssertLessThan(model.elapsedSeconds, 1)
        }
        await until(40) { !model.hasEnded && model.isPlaying && model.elapsedSeconds > 0.3 }
        XCTAssertFalse(model.hasEnded)
        XCTAssertTrue(model.isPlaying)
        XCTAssertLessThan(model.elapsedSeconds, model.totalSeconds - 2)
    }

    /// Closed while it was still loading: the place it was to go on from stays.
    private func keepsItsPlaceUnlessPlayed<Model: PlayerEngine>(_ model: Model) throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:9/\(UUID().uuidString).mp4"))
        defer {
            ResumePosition.forget(url.absoluteString)
            BrowsingStore.shared.removeWatching(url: url.absoluteString)
        }
        ResumePosition.save(1200, for: url.absoluteString)
        model.start(item: MediaItem(title: "Film", url: url), into: model.makeVideoView())
        model.stop()
        XCTAssertEqual(ResumePosition.seconds(url.absoluteString), 1200)
    }

    func testAVideoClosedBeforeItLoadsKeepsItsPlace() throws {
        try keepsItsPlaceUnlessPlayed(AVPlayerModel())
        try keepsItsPlaceUnlessPlayed(VLCPlayerModel())
    }

    func testAppleSaysWhenAVideoHasEnded() async throws { try await playsToItsEnd(AVPlayerModel()) }

    func testVLCSaysWhenAVideoHasEnded() async throws { try await playsToItsEnd(VLCPlayerModel()) }

    /// Let go of at once, libVLC's own thread could be the last to hold it, and
    /// ended the app.
    func testAClosedVLCPlayerIsKeptUntilItHasStopped() async throws {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
        weak var player: AnyObject?
        var model: VLCPlayerModel? = VLCPlayerModel()
        let view = try XCTUnwrap(model?.makeVideoView())
        player = model?.player
        model?.start(item: MediaItem(title: "Clip", url: clip, isLocal: true), into: view)
        let end = Date().addingTimeInterval(40)
        while model?.isPlaying != true, Date() < end { try await Task.sleep(nanoseconds: 100_000_000) }
        model?.stop()
        model = nil
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertNotNil(player, "gone while it may still be stopping")

        let gone = Date().addingTimeInterval(45)
        while player != nil, Date() < gone { try await Task.sleep(nanoseconds: 500_000_000) }
        XCTAssertNil(player, "never let go of")
        BrowsingStore.shared.removeWatching(url: clip.absoluteString)
    }
}
