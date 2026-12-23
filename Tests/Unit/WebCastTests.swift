import WebKit
import XCTest
@testable import PanuraPlayer

/// Casting to a web browser, over the app's real server.
@MainActor
final class WebCastTests: XCTestCase {
    private let manager = PanuraCastManager.shared
    private var servers: [StandInServer] = []
    private var sockets: [URLSessionWebSocketTask] = []

    override func setUp() async throws {
        manager.stop()
        XCTAssertTrue(manager.openWeb(), manager.webLink.error ?? "the server did not open")
    }

    override func tearDown() async throws {
        sockets.forEach { $0.cancel(with: .goingAway, reason: nil) }
        servers.forEach { $0.stop() }
        manager.stop()
        CastFlow.shared.cancel()
    }

    // MARK: getting in

    func testThePinLeadsToThePage() async throws {
        let (help, _) = try await get("/")
        XCTAssertTrue(text(help).contains("four digits"))
        let (_, ping) = try await get("/ping")
        XCTAssertEqual(ping.statusCode, 200)

        let page = try await enter()
        XCTAssertTrue(page.path.hasPrefix("/w/"))
        let (body, response) = try await get(page.path + "/")
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertTrue(text(body).contains("https://cast.panura.app"))
        XCTAssertFalse(text(body).contains("{{SITE}}"))
        for name in ["receiver.js", "hls.js", "icon.webp"] {
            let (file, answer) = try await get(page.path + "/" + name)
            XCTAssertEqual(answer.statusCode, 200, name)
            XCTAssertGreaterThan(file.count, 1000, name)
        }
        let (_, secret) = try await get(page.path + "/hls.LICENSE.txt")
        XCTAssertEqual(secret.statusCode, 404)
        let (_, wrongKey) = try await get("/w/0123456789abcdef0123456789abcdef/")
        XCTAssertEqual(wrongKey.statusCode, 404)
    }

    func testTenWrongPinsCloseTheDoor() async throws {
        let pin = try XCTUnwrap(manager.webLink.address).suffix(4)
        let wrong = pin == "0000" ? "0001" : "0000"
        for _ in 0..<10 {
            let (body, _) = try await get("/" + wrong)
            XCTAssertTrue(text(body).contains("not the number"))
        }
        let (body, _) = try await get("/" + pin)
        XCTAssertTrue(text(body).contains("not the number"))
    }

    func testOneScreenAtATimeAndOnlyWithTheKey() async throws {
        let key = try await enter().lastPathComponent
        let stranger = open("ws://127.0.0.1:8889/w/00000000000000000000000000000000")
        do {
            _ = try await stranger.receive()
            XCTFail("let in without the key")
        } catch {}

        let first = try await join(key)
        await until { self.manager.isTVConnected }
        XCTAssertTrue(manager.isTVConnected)
        XCTAssertEqual(manager.connectedTVName, "Test TV")
        XCTAssertEqual(manager.browserCaps, ["hevc"])

        _ = try await join(key)
        let replaced = try await next("replaced", from: first)
        XCTAssertEqual(replaced.type, "replaced")
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(manager.isTVConnected)
    }

    /// Stopping used to leave something behind that broke the next connection. That
    /// showed every few rounds, so one request without an answer in all of them is
    /// a CI machine standing still, which they do for many seconds; two are not.
    func testAScreenCanConnectRightAfterAStop() async throws {
        var unanswered: [String] = []
        for round in 0..<40 {
            _ = try await join(try await enter().lastPathComponent)
            await until { self.manager.isTVConnected }
            XCTAssertTrue(manager.isTVConnected)
            manager.stop()
            XCTAssertTrue(manager.openWeb())
            for ping in 0..<5 {
                do {
                    let (body, _) = try await fetch("http://127.0.0.1:8888/ping", timeout: 10)
                    XCTAssertEqual(text(body), "pong", "round \(round), request \(ping)")
                } catch {
                    unanswered.append("round \(round), request \(ping): \(error)")
                }
            }
            if unanswered.count > 1 { break }
        }
        XCTAssertLessThan(unanswered.count, 2, unanswered.joined(separator: "; "))
    }

    // MARK: casting

    func testPlaylistGoesThroughThePhoneWithItsHeaders() async throws {
        let site = try await serve { request in
            guard request.headers["referer"] == "https://example.com/" else { return .init(status: 403) }
            switch request.path {
            case "/film/master":
                return .init(headers: ["Content-Type": "text/plain"],
                             body: Data("#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\none.ts\n#EXT-X-ENDLIST\n".utf8))
            case "/film/one.ts": return .init(body: Data([0x47, 1, 2, 3]))
            case "/en.srt": return .init(body: Data("1\n00:00:01,500 --> 00:00:03,000\nHello\n".utf8))
            default: return .init(status: 404)
            }
        }
        let screen = try await join(try await enter().lastPathComponent)
        await until { self.manager.isTVConnected }

        var item = self.item(site.appendingPathComponent("film/master"))
        item.subtitles = [SubtitleTrack(url: site.appendingPathComponent("en.srt"), label: "English", language: "en")]
        manager.cast(item)
        let message = try await next("stream", from: screen)
        XCTAssertTrue(message.streamUrl.contains("/stream.m3u8?v="), message.streamUrl)
        XCTAssertTrue(message.headers.isEmpty)

        let (playlist, _) = try await fetch(message.streamUrl)
        let segment = try XCTUnwrap(text(playlist).components(separatedBy: "\n").first { $0.contains("/seg/") })
        let (bytes, _) = try await fetch(segment)
        XCTAssertEqual(bytes, Data([0x47, 1, 2, 3]))
        let (vtt, _) = try await fetch(try XCTUnwrap(message.subtitles.first).url)
        XCTAssertTrue(text(vtt).contains("00:00:01.500 --> 00:00:03.000\nHello"))
    }

    func testFilePassesRangesAndRefusals() async throws {
        let film = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
        let site = try await serve { request in
            guard request.path == "/film.mp4" else {
                return .init(status: 403, headers: ["Content-Type": "text/html"], body: Data("<html>No</html>".utf8))
            }
            guard let range = request.headers["range"] else {
                return .init(headers: ["Content-Type": "video/mp4"], body: film)
            }
            let ends = range.dropFirst(6).split(separator: "-").compactMap { Int($0) }
            let last = ends.count > 1 ? ends[1] : film.count - 1
            return .init(status: 206,
                         headers: ["Content-Type": "video/mp4",
                                   "Content-Range": "bytes \(ends[0])-\(last)/\(film.count)"],
                         body: film[ends[0]...last])
        }
        let screen = try await join(try await enter().lastPathComponent)
        await until { self.manager.isTVConnected }

        manager.cast(item(site.appendingPathComponent("film.mp4")))
        let good = try await next("stream", from: screen)
        XCTAssertTrue(good.streamUrl.contains("/stream.mp4?v="), good.streamUrl)
        let (whole, _) = try await fetch(good.streamUrl)
        XCTAssertEqual(whole, film)
        let (part, answer) = try await fetch(good.streamUrl, range: "bytes=150000-150099")
        XCTAssertEqual(answer.statusCode, 206)
        XCTAssertEqual(part, film[150_000...150_099])

        manager.cast(item(site.appendingPathComponent("gone.mp4")))
        let bad = try await next("stream", from: screen)
        let (page, refused) = try await fetch(bad.streamUrl)
        XCTAssertEqual(refused.statusCode, 403)
        XCTAssertTrue(page.isEmpty)
    }

    func testTheScreensReasonReachesThePhone() async throws {
        let screen = try await join(try await enter().lastPathComponent)
        await until { self.manager.isTVConnected }
        manager.cast(item(URL(string: "http://127.0.0.1:9/film.mp4")!))
        _ = try await next("stream", from: screen)
        XCTAssertTrue(manager.isCasting)

        try await screen.send(.string(#"{"type":"error","error":"No such format."}"#))
        await until { !self.manager.isCasting }
        XCTAssertFalse(manager.isCasting)
        await until { CastFlow.shared.stage == .failed("No such format.") }
        XCTAssertEqual(CastFlow.shared.stage, .failed("No such format."))
        XCTAssertTrue(manager.isTVConnected)
    }

    func testStatusAndTheEndOfAVideo() async throws {
        let screen = try await join(try await enter().lastPathComponent)
        await until { self.manager.isTVConnected }
        manager.cast(item(URL(string: "http://127.0.0.1:9/film.mp4")!))
        _ = try await next("stream", from: screen)

        func report(_ position: Int, playing: Bool) async throws {
            try await screen.send(.string(
                #"{"type":"status","positionMs":\#(position),"durationMs":60000,"isPlaying":\#(playing),"volume":0.5}"#
            ))
        }
        try await report(20_000, playing: true)
        await until { self.manager.playback.positionMs == 20_000 }
        XCTAssertEqual(manager.playback.durationMs, 60_000)
        manager.seek(byMs: 10_000)
        let control = try await next("control", from: screen)
        XCTAssertEqual(control.command, "seekBy")
        XCTAssertEqual(control.valueLong, 10_000)

        try await report(60_000, playing: false)
        await until { self.manager.playback.positionMs == 60_000 }
        XCTAssertTrue(manager.isCasting)
        try await report(60_000, playing: false)
        await until { !self.manager.isCasting }
        XCTAssertFalse(manager.isCasting)
    }

    /// The page itself, in a real browser engine: it loads, connects, and plays.
    func testThePageConnectsAndPlays() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 300), configuration: configuration)
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        window?.addSubview(web)
        defer { web.removeFromSuperview() }

        let address = try XCTUnwrap(manager.webLink.address)
        web.load(URLRequest(url: URL(string: "http://" + address)!))
        await until(30) { self.manager.isTVConnected }
        XCTAssertTrue(manager.isTVConnected, "the page never connected")
        XCTAssertTrue(manager.needsTap)

        let clip = try XCTUnwrap(Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4"))
        manager.castLocal(file: clip, title: "Clip")
        _ = try? await web.evaluateJavaScript("document.getElementById('start').click()")
        await until(10) { !self.manager.needsTap }
        XCTAssertFalse(manager.needsTap, "the press was not reported")
        await until(30) { self.manager.playback.positionMs > 500 || self.manager.receiverError != nil }
        XCTAssertNil(manager.receiverError)
        XCTAssertGreaterThan(manager.playback.positionMs, 500)
        XCTAssertGreaterThan(manager.playback.durationMs, 10_000)
    }

    // MARK: pairing

    func testPairing() async throws {
        let real = WebPairing.api
        let remembered = WebPairing.screens
        defer { WebPairing.api = real }
        remembered.forEach(WebPairing.forget)
        let site = try await serve { request in
            guard let sent = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let phone = sent["phone"] as? [String: String],
                  phone["key"]?.count == 32, phone["host"] == "192.168.1.5", phone["name"] == "Phone"
            else { return .init(status: 400) }
            if sent["screen"] as? String == "abc" { return .init(body: Data(#"{"waiting":false}"#.utf8)) }
            switch sent["code"] as? String {
            case "482913":
                return .init(body: Data(#"{"screen":{"id":"abc","name":"Samsung TV"},"waiting":true}"#.utf8))
            case "999999": return .init(status: 429)
            default: return .init(status: 404)
            }
        }
        WebPairing.api = site.appendingPathComponent("api/join")
        let phone = WebPairing.Phone(host: "192.168.1.5", key: WebReceiver().key, name: "Phone")
        let screen = WebScreen(id: "abc", name: "Samsung TV")

        let joined = await WebPairing.join(code: "482913", phone: phone)
        XCTAssertEqual(joined, .sent(screen, open: true))
        XCTAssertEqual(WebPairing.screens, [screen])
        let called = await WebPairing.call(screen, phone: phone)
        XCTAssertEqual(called, .sent(screen, open: false))
        let unknown = await WebPairing.join(code: "000000", phone: phone)
        XCTAssertEqual(unknown, .failed("No screen is showing that code. Check it and try again."))
        let tooMany = await WebPairing.join(code: "999999", phone: phone)
        XCTAssertEqual(tooMany, .failed("Too many tries. Wait a minute, then try again."))
        WebPairing.forget(screen)
        XCTAssertTrue(WebPairing.screens.isEmpty)
    }

    func testLinksAndAddresses() {
        XCTAssertEqual(WebReceiver.code(from: URL(string: "panura://cast/482913")!), "482913")
        for bad in ["panura://cast/48291", "panura://cast/48291a", "panura://other/482913", "https://cast/482913"] {
            XCTAssertNil(WebReceiver.code(from: URL(string: bad)!), bad)
        }
        XCTAssertEqual(PanuraCastServer.rank("en0"), 0)
        XCTAssertNil(PanuraCastServer.rank("pdp_ip0"))
        XCTAssertNil(PanuraCastServer.rank("utun3"))
        XCTAssertTrue(PanuraCastServer.isPrivate("172.20.10.1"))
        XCTAssertFalse(PanuraCastServer.isPrivate("172.32.0.1"))
        XCTAssertFalse(PanuraCastServer.isPrivate("100.64.0.1"))
    }

    /// A Panura TV drops a message with a field it does not know.
    func testBrowserFieldsAreNeverSent() throws {
        var message = CastMessage(type: "hello")
        message.caps = ["hevc"]
        message.needsTap = true
        message.error = "no"
        let sent = text(try JSONEncoder().encode(message))
        XCTAssertFalse(sent.contains("caps") || sent.contains("needsTap") || sent.contains("error"), sent)
        XCTAssertTrue(sent.contains("deviceName") && sent.contains("subtitleHeaders"), sent)
    }

    // MARK: helpers

    private func item(_ url: URL) -> MediaItem {
        var item = MediaItem(id: url.absoluteString, title: "Film", url: url, isLocal: false)
        item.headers = ["Referer": "https://example.com/"]
        return item
    }

    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    private func serve(_ answer: @escaping (StandInServer.Request) -> StandInServer.Reply) async throws -> URL {
        let server = try StandInServer(answer)
        servers.append(server)
        return try await server.start()
    }

    private func get(_ path: String) async throws -> (Data, HTTPURLResponse) {
        try await fetch("http://127.0.0.1:8888" + path)
    }

    private func fetch(
        _ address: String, range: String? = nil, timeout: TimeInterval = 20
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(
            url: try XCTUnwrap(URL(string: address)), cachePolicy: .reloadIgnoringLocalCacheData
        )
        request.timeoutInterval = timeout
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, try XCTUnwrap(response as? HTTPURLResponse))
    }

    /// Types the address the phone shows; returns the page it leads to.
    private func enter() async throws -> URL {
        let address = try XCTUnwrap(manager.webLink.address)
        let (_, response) = try await fetch("http://" + address)
        return try XCTUnwrap(response.url)
    }

    private func open(_ address: String) -> URLSessionWebSocketTask {
        let socket = URLSession.shared.webSocketTask(with: URL(string: address)!)
        sockets.append(socket)
        socket.resume()
        return socket
    }

    private func join(_ key: String) async throws -> URLSessionWebSocketTask {
        let socket = open("ws://127.0.0.1:8889/w/" + key)
        try await socket.send(.string(#"{"type":"hello","deviceName":"Test TV","caps":["hevc"],"needsTap":true}"#))
        return socket
    }

    private func next(_ type: String, from socket: URLSessionWebSocketTask) async throws -> CastMessage {
        let limit = Task {
            try await Task.sleep(for: .seconds(20))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { limit.cancel() }
        while true {
            guard case let .string(json) = try await socket.receive() else { continue }
            let message = try JSONDecoder().decode(CastMessage.self, from: Data(json.utf8))
            if message.type == type { return message }
        }
    }

    private func until(_ seconds: Double = 10, _ done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
