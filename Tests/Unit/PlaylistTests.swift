import SwiftUI
import XCTest
@testable import PanuraPlayer

/// Playlists and file servers: what is read off them, and what is kept.
@MainActor
final class PlaylistTests: XCTestCase {
    private let store = IPTVStore.shared
    private var server: StandInServer!
    private var address = ""
    private let asked = Asked()

    override func setUp() async throws {
        let asked = self.asked
        server = try StandInServer { request in
            asked.note(request.path)
            return Self.answer(request.path)
        }
        address = try await server.start().absoluteString
    }

    override func tearDown() async throws {
        store.close()
        store.sources.filter { $0.name == "Test" }.forEach(store.remove)
        BrowsingStore.shared.watchLater.filter { $0.isStream == true }
            .forEach { BrowsingStore.shared.removeWatchLater(url: $0.url) }
        server.stop()
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        func note(_ path: String) { lock.withLock { paths.append(path) } }
        var all: [String] { lock.withLock { paths } }
    }

    /// A panel, as loose with its types as the real ones, and a few other addresses.
    private nonisolated static func answer(_ path: String) -> StandInServer.Reply {
        func reply(_ text: String) -> StandInServer.Reply { .init(body: Data(text.utf8)) }
        if path.contains("get_live_categories") {
            return reply(#"[{"category_id":"1","category_name":"News"},{"category_id":2,"category_name":"Sports, live"}]"#)
        }
        if path.contains("get_live_streams") {
            return reply(#"[{"stream_id":10,"name":"One","category_id":1},{"stream_id":"11","name":"Two","category_id":"1"},{"stream_id":12,"name":"Three, too","category_id":"2"}]"#)
        }
        if path.contains("get_vod_categories") {
            return reply(#"[{"category_id":"7","category_name":"Drama"},{"category_id":"8","category_name":"Comedy"}]"#)
        }
        if path.contains("get_vod_streams") {
            return reply(#"[{"stream_id":20,"name":"Crouching Tiger, Hidden Dragon","category_id":"7","container_extension":"mkv"},{"stream_id":21,"name":"Funny","category_id":8}]"#)
        }
        if path.contains("player_api.php") {
            return reply(#"{"user_info":{"auth":\#(path.contains("username=nobody") ? 0 : 1),"status":"Active"}}"#)
        }
        if path == "/list.m3u" {
            return reply("#EXTM3U\n#EXTINF:-1 group-title=\"A\",One\nhttp://example.com/1.ts\n")
        }
        return reply("<!DOCTYPE html>\n<html><body>Sign in</body></html>")
    }

    private func panel(_ user: String = "somebody") -> IPTVSource {
        var source = IPTVSource()
        source.name = "Test"
        source.host = address
        source.username = user
        return source
    }

    private func list(_ path: String) -> IPTVSource {
        var source = IPTVSource()
        source.name = "Test"
        source.kind = .m3u
        source.address = path
        return source
    }

    // MARK: groups

    func testTheGroupsOfAPanelComeBackFromTheCopyToo() async {
        let source = panel()
        let problem = await store.add(source, password: "")
        XCTAssertNil(problem)
        let before = asked.all.count

        for visit in 1...2 {
            await store.load(source)
            XCTAssertEqual(store.groupSizes, ["News": 2, "Sports, live": 1], "visit \(visit)")
            XCTAssertEqual(store.channels.map(\.name), ["One", "Two", "Three, too"], "visit \(visit)")
            await store.loadSection(.movies)
            XCTAssertEqual(store.groupSizes, ["Drama": 1, "Comedy": 1], "visit \(visit)")
            XCTAssertEqual(store.movies.first?.name, "Crouching Tiger, Hidden Dragon", "visit \(visit)")
            store.close()
        }
        // The channels came with the adding, and the films once: two calls.
        XCTAssertEqual(asked.all.count - before, 2, asked.all.suffix(6).joined(separator: "\n"))
    }

    func testNamesAndGroupsMayHoldCommas() {
        let channels = StreamModel.parse(
            """
            #EXTM3U
            #EXTINF:-1 tvg-logo="http://a.example/1,2.png" group-title="News, Sport",Channel 1
            http://example.com/1.ts
            #EXTINF:7200 GROUP-TITLE="Films",The Good, the Bad and the Ugly
            http://example.com/2.mp4
            #EXTINF:-1,group-title="Kids",Channel 3
            http://example.com/3.ts
            #EXTINF:-1 tvg-name="5" TV",Channel 4
            http://example.com/4.ts
            http://example.com/5.ts
            """,
            base: URL(string: "http://example.com/list.m3u")!
        )
        XCTAssertEqual(
            channels.map(\.name),
            ["Channel 1", "The Good, the Bad and the Ugly", "Channel 3", "Channel 4", "5.ts"]
        )
        XCTAssertEqual(channels.map(\.group), ["News, Sport", "Films", "Kids", nil, nil])
    }

    func testThreePostersAndFourChannelsAcrossAPhone() {
        for width in [320, 375, 393, 402, 430, 440] as [CGFloat] {
            XCTAssertEqual(IPTVView.across(width, posters: true), 3, "\(width)")
            XCTAssertEqual(IPTVView.across(width, posters: false), 4, "\(width)")
        }
    }

    func testTheGroupsPanelIsAsTallAsItsGroups() async {
        let few = await panelHeight(groups: 3), some = await panelHeight(groups: 14)
        let many = await panelHeight(groups: 200)
        XCTAssertLessThan(few, 190)
        XCTAssertGreaterThan(some, few)
        XCTAssertLessThan(some, 370)
        // Scrolls, with a search under it.
        XCTAssertGreaterThan(many, 380)
        XCTAssertLessThan(many, 520)
    }

    private func panelHeight(groups count: Int) async -> CGFloat {
        let groups = Dictionary(uniqueKeysWithValues: (1...count).map { ("Group \($0)", $0) })
        let host = UIHostingController(rootView: GroupPanel(groups: groups, selection: .constant(nil)))
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first?.addSubview(host.view)
        defer { host.view.removeFromSuperview() }
        // It learns the height of what is in it once that is on the screen.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        return host.sizeThatFits(in: CGSize(width: 390, height: 800)).height
    }

    // MARK: adding and changing

    func testAPlaylistThatDoesNotOpenIsNotSaved() async {
        let count = store.sources.count
        for (source, words) in [
            (panel("nobody"), "The server rejected that username or password."),
            (list(address + "/login"), "That address answered, but there was no channel list in it."),
            (list("http://127.0.0.1:9/list.m3u"),
             "Nothing answered at that address. Check the port, and that the server is running."),
            (list("list.m3u"), "That address is not valid. It should start with http:// or https://"),
        ] {
            let problem = await store.add(source, password: "")
            XCTAssertEqual(problem, words)
        }
        XCTAssertEqual(store.sources.count, count)

        let problem = await store.add(list(address + "/list.m3u"), password: "")
        XCTAssertNil(problem)
        XCTAssertEqual(store.sources.count, count + 1)
    }

    func testAnotherSignInForgetsTheOldList() async {
        var source = panel()
        _ = await store.add(source, password: "")
        await store.load(source)
        let calls = asked.all.count

        store.save(source, password: "")
        await store.load(source)
        XCTAssertEqual(store.channels.count, 3)
        XCTAssertEqual(asked.all.count, calls, "the same playlist was fetched again")

        source.username = "else"
        store.save(source, password: "")
        XCTAssertEqual(store.open?.username, "else")
        XCTAssertTrue(store.channels.isEmpty)
        await store.load(source)
        XCTAssertEqual(store.channels.count, 3)
        XCTAssertTrue(asked.all.last?.contains("username=else") == true)
    }

    // MARK: watch later

    func testAFilmOfAPlaylistWaitsAsAFilm() throws {
        let library = BrowsingStore.shared
        let film = MediaItem(
            title: "Funny", url: URL(string: "http://example.com/movie/a/b/21.mp4")!,
            thumbnailURL: URL(string: "http://example.com/21.jpg")
        )
        library.toggleWatchLater(film)
        let kept = try XCTUnwrap(library.watchLater.first { $0.url == film.url.absoluteString }?.stream)
        XCTAssertEqual(kept.url, film.url)
        XCTAssertEqual(kept.title, "Funny")
        XCTAssertEqual(kept.thumbnailURL, film.thumbnailURL)
        library.toggleWatchLater(film)
        XCTAssertFalse(library.isWatchLater(film.url.absoluteString))

        // One from before: a page to look for the video on.
        let old = try JSONDecoder().decode(
            SiteEntry.self,
            from: Data(#"{"url":"https://example.com/film","title":"Film","visits":1,"lastVisit":0}"#.utf8)
        )
        XCTAssertNil(old.stream)
    }

    // MARK: file servers

    func testAServersAddressLeadsToTheFolderItStartsIn() {
        var server = NetworkServer()
        server.host = "192.168.1.5"
        let expected: [(NetworkServer.Scheme, String, Int?, String, String)] = [
            (.smb, "Movies", nil, "", "smb://192.168.1.5/Movies/"),
            (.smb, "/My Films/New/", nil, "me", "smb://me@192.168.1.5/My%20Films/New/"),
            (.ftp, "/pub", 2121, "", "ftp://192.168.1.5:2121/pub/"),
            (.sftp, "/", 22, "me", "sftp://me@192.168.1.5/"),
            (.sftp, "", nil, "", "sftp://192.168.1.5/"),
            (.nfs, "/volume1/video", nil, "me", "nfs://192.168.1.5/volume1/video/"),
        ]
        for (scheme, path, port, user, address) in expected {
            (server.scheme, server.path, server.port, server.user) = (scheme, path, port, user)
            XCTAssertEqual(server.url?.absoluteString, address)
        }
    }

    func testAServersPasswordIsOnlyInTheAddressLibVLCOpens() throws {
        let store = NetworkServerStore.shared
        var nas = NetworkServer()
        (nas.scheme, nas.host, nas.user) = (.sftp, "nas-\(UUID().uuidString).invalid", "me@home")
        store.save(nas, password: "p@ss/1")
        defer { store.remove(nas) }
        guard store.password(for: nas) == "p@ss/1" else { throw XCTSkip("no Keychain here") }
        let host = nas.host

        let film = try XCTUnwrap(URL(string: "sftp://me%40home@\(host)/films/a%20b.mkv"))
        let opened = "sftp://me%40home:p%40ss%2F1@\(host)/films/a%20b.mkv"
        XCTAssertEqual(FileSignIn.signed(film).absoluteString, opened)
        XCTAssertEqual(FileSignIn.bare(try XCTUnwrap(URL(string: opened))), film)
        // As listed by a libVLC that leaves out who asked, or says the port.
        for listed in ["sftp://\(host)/films/a%20b.mkv", "SFTP://me%40home@\(host)/films/a%20b.mkv"] {
            XCTAssertEqual(FileSignIn.bare(try XCTUnwrap(URL(string: listed))), film)
        }
        let port = try XCTUnwrap(URL(string: "sftp://\(host):22/films/"))
        XCTAssertEqual(FileSignIn.signed(port).absoluteString, "sftp://me%40home:p%40ss%2F1@\(host):22/films/")
        // Another server, another person and another kind of address are not its business.
        for other in ["sftp://\(host):2222/a.mkv", "sftp://you@\(host)/a.mkv", "ftp://\(host)/a.mkv",
                      "https://me:secret@\(host)/a.mkv", "nfs://\(host)/a.mkv"] {
            XCTAssertEqual(FileSignIn.signed(try XCTUnwrap(URL(string: other))).absoluteString, other)
        }
    }

    func testAPasswordInATypedOrSavedAddressMovesToTheKeychain() throws {
        let place = "nas-\(UUID().uuidString.lowercased()).invalid/films/one.mkv"
        let typed = "ftp://me:s3cret%21@\(place)", bare = "ftp://me@\(place)"
        XCTAssertEqual(FileSignIn.keeping(typed), bare)
        defer { FileSignIn.forget(bare) }
        XCTAssertEqual(FileSignIn.keeping("https://me:pw@example.com/a b.mkv"), "https://me:pw@example.com/a b.mkv")

        // Saved by an earlier version, with everything that hangs on the address.
        let store = BrowsingStore.shared
        let film = MediaItem(title: "One", url: try XCTUnwrap(URL(string: typed)), isLocal: false)
        store.beginWatching(film)
        store.updateWatching(url: film.url, position: 300, duration: 3000)
        store.markWatched(film)
        store.addWatchLater(url: typed, title: "One")
        ResumePosition.save(300, for: typed)
        store.moveSignIns()
        defer {
            store.removeWatching(url: bare)
            store.removeWatchLater(url: bare)
            store.unmarkWatched(bare)
        }
        XCTAssertEqual(ResumePosition.seconds(bare), 300)
        XCTAssertTrue(store.isWatchLater(bare))
        let saved = UserDefaults.standard.dictionaryRepresentation()
        let written = saved.map { key, value in
            key + ((value as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "\(value)")
        }
        XCTAssertFalse(written.contains { $0.contains("s3cret") })

        guard !Keychain.get("address.ftp://me@\(place.prefix { $0 != "/" }):0").isEmpty else {
            throw XCTSkip("no Keychain here")
        }
        XCTAssertEqual(FileSignIn.signed(try XCTUnwrap(URL(string: bare))).absoluteString, typed)
        FileSignIn.forget(bare)
        XCTAssertEqual(FileSignIn.signed(try XCTUnwrap(URL(string: bare))).absoluteString, bare)
    }

    /// Tests/nfs-server.py, which the workflow starts beside the simulator.
    func testAFolderOnAnNFSServerOpensAndPlays() async throws {
        var nas = NetworkServer()
        nas.scheme = .nfs
        nas.host = "127.0.0.1"
        nas.path = "/media"
        // Left over from another kind: NFS has nobody to give them to.
        nas.user = "somebody"
        XCTAssertEqual(nas.url?.absoluteString, "nfs://127.0.0.1/media/")

        let browser = NetworkBrowser.shared
        defer { browser.close() }
        browser.open(nas)
        await until(30) { !browser.isLoading }
        if browser.entries.isEmpty, ProcessInfo.processInfo.environment["NFS_SERVER"] == nil {
            throw XCTSkip("no NFS server on this Mac")
        }
        XCTAssertEqual(browser.entries.map(\.name), ["Films", "clip.mp4"], browser.failure ?? "")

        let clip = try XCTUnwrap(browser.entries.last)
        let lasts = await length(of: NetworkBrowser.item(for: clip))
        XCTAssertEqual(lasts, "0:40")

        browser.enter(try XCTUnwrap(browser.entries.first))
        await until(30) { !browser.isLoading }
        XCTAssertEqual(browser.entries.map(\.name), ["film.mp4"], browser.failure ?? "")
    }

    /// A NAS that has stopped its disks lets nobody in for six seconds.
    func testASleepingNFSServerIsWaitedFor() async throws {
        guard ProcessInfo.processInfo.environment["NFS_SERVER"] != nil else {
            throw XCTSkip("no NFS server on this Mac")
        }
        var nas = NetworkServer()
        nas.scheme = .nfs
        nas.host = "127.0.0.1"
        nas.path = "/sleepy-folder"
        let browser = NetworkBrowser.shared
        defer { browser.close() }
        browser.open(nas)
        await until(30) { !browser.isLoading }
        XCTAssertEqual(browser.entries.map(\.name), ["Films", "clip.mp4"], browser.failure ?? "")

        let film = try XCTUnwrap(URL(string: "nfs://127.0.0.1/sleepy-film/clip.mp4"))
        let lasts = await length(of: MediaItem(title: "clip", url: film, isLocal: false))
        XCTAssertEqual(lasts, "0:40")
    }

    /// Asked again only when the time ran out, and only for as long as promised.
    func testOnlyASlowNFSServerIsAskedAgain() throws {
        let nfs = try XCTUnwrap(URL(string: "nfs://nas/media/"))
        let smb = try XCTUnwrap(URL(string: "smb://nas/media/"))
        let start = Date()
        func again(_ url: URL, last: Double, now: Double) -> Bool {
            SlowNFS.deservesAnother(
                url, firstAskedAt: start, askedAt: start.addingTimeInterval(last),
                now: start.addingTimeInterval(now)
            )
        }
        XCTAssertTrue(again(nfs, last: 0, now: 6))
        XCTAssertTrue(again(nfs, last: 6, now: 12))
        XCTAssertFalse(again(nfs, last: 0, now: 0.2), "it said no")
        XCTAssertFalse(again(nfs, last: 12, now: 21), "twenty seconds are up")
        XCTAssertFalse(again(smb, last: 0, now: 6), "nothing wrong with the others")
    }

    /// Plays it with VLC and says how long it is.
    private func length(of item: MediaItem) async -> String {
        let model = VLCPlayerModel()
        let view = model.makeVideoView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 225)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first?.addSubview(view)
        defer {
            model.stop()
            view.removeFromSuperview()
        }
        model.start(item: item, into: view)
        await until(40) { model.total != "0:00" || model.failure != nil }
        XCTAssertNil(model.failure, model.failureDetail ?? "")
        return model.total
    }

    private func until(_ seconds: Double, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
    }
}
