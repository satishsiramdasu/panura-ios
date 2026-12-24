import Foundation
import Network
import Swifter
import UIKit

/// The phone half of PanuraCast: a Bonjour advertisement, a WebSocket server the
/// TV connects back to, and an HTTP proxy that fetches the stream with headers
/// the TV cannot send itself.
///
/// Roles are the reverse of what "casting" suggests — the **phone is the server**
/// and the TV is the client. The TV finds us over `_panura._tcp.` on :8888, then
/// opens a WebSocket to :8889. Both ports are fixed because the Android receiver
/// hard-codes them.
final class PanuraCastServer: NSObject {
    static let httpPort: UInt16 = 8888
    static let socketPort: UInt16 = 8889
    /// No trailing dot: Network framework rejects the NetService/Android form.
    static let serviceType = "_panura._tcp"

    /// New ones on every start. A stopped `HttpServer`'s accept loop calls
    /// `stop()` once more on its way out, and on a reused one that can land
    /// after the restart and take the new listener down.
    private var http = HttpServer()
    private var socket = HttpServer()
    /// Set while the other end is a web browser rather than a Panura TV.
    private var web: WebReceiver?
    /// Told to every film being written out, so that it ends with the server.
    private var run = Run()
    private final class Run: @unchecked Sendable {
        private let lock = NSLock()
        private var ended = false
        func end() { lock.lock(); ended = true; lock.unlock() }
        func check() throws {
            lock.lock(); defer { lock.unlock() }
            if ended { throw CancellationError() }
        }
    }
    /// Bonjour advertisement. `NWListener` rather than `NetService` — the latter
    /// is the legacy API and publishes unreliably on current iOS.
    ///
    /// It owns its own socket on an OS-chosen port, which is fine: the receiver
    /// discards the resolved port and connects to :8889 by convention, so only
    /// the A record (this device's address) actually matters. Trying to make the
    /// advertisement own :8888 would just collide with the HTTP server.
    private var advertiser: NWListener?

    private var clients: [WebSocketSession] = []
    /// Last "stream" message, replayed to any client that connects afterwards.
    /// The TV finishes discovery and connects *after* the phone has already sent
    /// the stream, so a one-shot broadcast would be lost — the same late-join
    /// problem the Android side solves this way.
    private var lastStream: String?

    /// Registered upstream URLs for `/pl/` and `/seg/`, so a rewritten playlist
    /// can point back here without stuffing a URL into a query string.
    private var targets: [String: URL] = [:]
    private var targetIDs: [String: String] = [:]
    private var counter = 0

    private let lock = NSLock()
    /// Held across a whole message. A frame is three writes, and one landing
    /// inside another is a protocol error a browser hangs up on.
    private let writeLock = NSLock()

    /// Stream currently being served, with the headers to fetch it.
    var streamURL: URL?
    var headers: [String: String] = [:]
    /// A master playlist to hand over verbatim instead of fetching
    /// `streamURL`. Set by `CastAudioMaster` to give a Chromecast a stream
    /// with one audio rendition instead of five.
    ///
    /// Served as it is, with no rewriting, because every URI in it is already
    /// absolute and upstream — so this answers one request of about a kilobyte
    /// and the television streams the video straight from the CDN. Must be
    /// cleared by anything that sets `streamURL` for its own purposes, or a
    /// later cast is handed the previous film's playlist.
    var masterOverride: String?
    /// A stream whose audio this phone is folding into its video, segment by
    /// segment, for a television that cannot play the two separately.
    ///
    /// Unlike `masterOverride` — a kilobyte, once — this one puts the phone in
    /// the path of the whole film: every segment the TV asks for is fetched
    /// here, muxed, and handed on. Cleared by anything that sets `streamURL`,
    /// for the same reason and with more at stake: a stale session would serve
    /// the previous film's pictures under this film's playlist.
    var remux: CastRemux.Session?
    /// Subtitles for a Chromecast, already turned into WebVTT on this phone.
    /// Served from memory: a receiver only reads text tracks it can fetch
    /// across origins, in WebVTT, and most subtitle hosts offer neither.
    var subtitleFiles: [Data] = []
    /// A file on this phone being cut into segments as the TV asks. See
    /// `LocalStream`. Replacing it stops the one before.
    var localStream: LocalStream? {
        didSet { if oldValue !== localStream { oldValue?.close() } }
    }

    var onMessage: ((CastMessage) -> Void)?
    var onClientCountChanged: ((Int) -> Void)?
    /// (advertising, error) — fires when Bonjour actually publishes or fails.
    var onAdvertisingChanged: ((Bool, String?) -> Void)?
    /// (what, status, bytes) for each upstream fetch the TV triggered. The only
    /// way to tell "the TV never asked" from "it asked and got a 403".
    var onProxyRequest: ((String, Int, Int) -> Void)?

    // MARK: lifecycle

    private(set) var isRunning = false

    /// With `web`, serves that page to a browser and does not advertise: a
    /// browser is given the address, and a Panura TV finding it would be turned
    /// away at the socket.
    func start(web: WebReceiver? = nil) -> Bool {
        guard !isRunning else { return true }
        self.web = web
        guard bind() else {
            self.web = nil
            return false
        }
        if web == nil { advertise() }
        isRunning = true
        return true
    }

    private func bind() -> Bool {
        for attempt in 0..<4 {
            // A listener closed a moment ago can still be holding the port.
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.05) }
            http = HttpServer()
            socket = HttpServer()
            run = Run()
            routeHTTP()
            routeSocket()
            do {
                // Not the default, which is the priority iOS gives work nobody
                // is waiting for: a busy phone leaves it for many seconds.
                try http.start(Self.httpPort, forceIPv4: true, priority: .userInitiated)
                try socket.start(Self.socketPort, forceIPv4: true, priority: .userInitiated)
                return true
            } catch {
                http.stop()
                socket.stop()
            }
        }
        return false
    }

    /// Opens the ports again after iOS took them away, keeping the session: a
    /// browser still showing the page reconnects to it by itself.
    func rebuild() -> Bool {
        close()
        lock.lock()
        clients.removeAll()
        lock.unlock()
        isRunning = bind()
        return isRunning
    }

    /// Stops both listeners, once whoever is connected has been let go.
    ///
    /// `HttpServer.stop()` closes sockets its own threads are still holding. The
    /// number is then given to the next connection made, and what those threads
    /// write last lands in it: a screen connecting straight after a stop got a
    /// broken answer. So they are hung up on first, and finish by themselves.
    private func close() {
        run.end()
        lock.lock()
        // The numbers and not the sessions: one kept past its end writes a last
        // time when it is let go. Not public, though nothing else will do.
        let open = clients.compactMap { session in
            Mirror(reflecting: session.socket).children
                .first { $0.label == "socketFileDescriptor" }?.value as? Int32
        }
        for number in open { _ = Darwin.shutdown(number, SHUT_RDWR) }
        lock.unlock()
        for _ in 0..<30 where !open.isEmpty {
            lock.lock()
            let left = clients.count
            lock.unlock()
            if left == 0 { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        http.stop()
        socket.stop()
    }

    /// Whether the server still answers. It does not after a suspension, and
    /// nothing says so.
    static func isAnswering() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(httpPort)/ping") else { return false }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return false }
        return data == Data("pong".utf8)
    }

    func stop() {
        advertiser?.cancel()
        advertiser = nil
        close()
        lock.lock()
        clients.removeAll()
        lastStream = nil
        targets.removeAll()
        targetIDs.removeAll()
        lock.unlock()
        web = nil
        isRunning = false
    }

    /// Publishes `_panura._tcp` so the TV can find this device.
    ///
    /// Reports through `onAdvertisingChanged` rather than assuming success:
    /// publishing fails silently when local-network permission is denied, and
    /// showing "waiting for a TV" while nothing is advertised sends the user
    /// looking at the TV for a fault that is on the phone.
    private func advertise() {
        do {
            let listener = try NWListener(using: .tcp)
            // Network framework wants the type WITHOUT a trailing dot, unlike
            // NetService and unlike the Android constant.
            listener.service = NWListener.Service(
                name: UIDevice.current.name,
                type: Self.serviceType
            )
            // We never serve anything on this socket; it exists so the service
            // has something to advertise.
            listener.newConnectionHandler = { $0.cancel() }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.onAdvertisingChanged?(true, nil)
                case .failed(let error):
                    self?.onAdvertisingChanged?(false, Self.describe(error))
                case .cancelled:
                    self?.onAdvertisingChanged?(false, nil)
                default:
                    break
                }
            }
            listener.start(queue: .main)
            advertiser = listener
        } catch {
            onAdvertisingChanged?(false, error.localizedDescription)
        }
    }

    /// Turns an NWError into something a user can act on.
    ///
    /// -65555 is `kDNSServiceErr_NoAuth`: mDNS refusing to publish because the
    /// app has no Local Network permission. It is by far the most common failure
    /// here and the raw description ("NoAuth") names neither the cause nor the
    /// fix, so it gets spelled out.
    static func describe(_ error: NWError) -> String {
        if case .dns(let code) = error, code == -65555 {
            return "Local Network access is off for Panura. Settings → Privacy & "
                + "Security → Local Network → Panura. (If Panura isn't listed, "
                + "reinstall the app so iOS asks for the permission.)"
        }
        return error.localizedDescription
    }

    // MARK: messaging

    func send(_ message: CastMessage) {
        guard let data = try? JSONEncoder().encode(message),
              let json = String(data: data, encoding: .utf8) else { return }
        lock.lock()
        switch message.type {
        case "stream": lastStream = json
        case "stop", "bye": lastStream = nil
        default: break
        }
        let snapshot = clients
        lock.unlock()
        for client in snapshot { write(json, to: client) }
    }

    /// A screen that could not play it must not be handed it again.
    func forgetStream() {
        lock.lock()
        lastStream = nil
        lock.unlock()
    }

    private func write(_ text: String, to session: WebSocketSession) {
        writeLock.lock()
        session.writeText(text)
        writeLock.unlock()
    }

    private func routeSocket() {
        let web = self.web
        let accept = websocket(
            text: { [weak self] session, text in
                guard let self, let data = text.data(using: .utf8),
                      let message = try? JSONDecoder().decode(CastMessage.self, from: data)
                else { return }
                self.lock.lock()
                let current = self.clients.contains { $0 === session }
                self.lock.unlock()
                if current { self.onMessage?(message) }
            },
            connected: { [weak self] session in
                guard let self else { return }
                self.lock.lock()
                // One screen at a time: a second browser takes over.
                let replaced = web == nil ? [] : self.clients
                if web != nil { self.clients.removeAll() }
                self.clients.append(session)
                let replay = self.lastStream
                let count = self.clients.count
                self.lock.unlock()
                // Late joiner: hand it whatever is currently playing.
                if let replay { self.write(replay, to: session) }
                for old in replaced {
                    self.write(#"{"type":"replaced"}"#, to: old)
                    self.writeLock.lock()
                    old.writeCloseFrame()
                    self.writeLock.unlock()
                }
                self.onClientCountChanged?(count)
            },
            disconnected: { [weak self] session in
                guard let self else { return }
                self.lock.lock()
                self.clients.removeAll { $0 === session }
                let count = self.clients.count
                self.lock.unlock()
                self.onClientCountChanged?(count)
            }
        )
        if let web {
            socket["/w/:key"] = { request in
                request.params[":key"] == web.key ? accept(request) : .notFound
            }
        } else {
            // A Panura TV sends no Origin; every browser does. Without this any
            // web page open on the network could drive the cast.
            socket["/"] = { request in
                request.headers["origin"] == nil ? accept(request) : .forbidden
            }
        }
    }

    // MARK: HTTP proxy

    /// Headers every response carries.
    ///
    /// **A Cast receiver fetches adaptive streams with XHR, so the browser
    /// rules apply.** Google's media docs are explicit — "with adaptive
    /// bitrate streaming protocols, you must implement CORS" — and a manifest
    /// the receiver is refused shows up as error 3116403, which the error
    /// reference attributes to exactly this. No `Access-Control-Allow-Origin`
    /// means the receiver never gets to parse the playlist at all, and from
    /// the sofa that is indistinguishable from a stream it cannot decode.
    ///
    /// It is also why casting these streams *directly* works: the CDN sends
    /// this very set. Serving a playlist from the phone without it put a
    /// stricter server in front of the same video.
    ///
    /// `Expose-Headers` matters as much as the first line. Ranged segment
    /// reads are answered with `Content-Range`, and a response whose length
    /// and range the receiver cannot read is one it cannot seek in.
    ///
    /// Harmless to Panura's own receiver, which plays with ExoPlayer natively
    /// and has never cared what a browser would make of these.
    static let cors = [
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
        "Access-Control-Allow-Headers": "Range, Origin, Accept, Content-Type",
        "Access-Control-Expose-Headers": "Content-Length, Content-Range, Accept-Ranges",
    ]

    /// The answer to a preflight: the headers and nothing else.
    private static var preflight: HttpResponse {
        .raw(204, "No Content", cors) { _ in }
    }

    /// A playlist, with the headers that let a receiver read it.
    ///
    /// `.ok(.data(_:contentType:))` cannot carry extra headers, which is how
    /// every playlist this server ever served went out without CORS.
    private static func playlist(_ data: Data) -> HttpResponse {
        var headers = cors
        headers["Content-Type"] = "application/vnd.apple.mpegurl"
        headers["Content-Length"] = "\(data.count)"
        return .raw(200, "OK", headers) { try $0.write(data) }
    }

    /// Proxy URL for `streamURL`, matching Android's `CastServer.proxyUrl` — the
    /// extension is what tells the TV's player which container to expect, so a
    /// progressive file must not be advertised as a playlist.
    static func proxyURL(for stream: URL?) -> String? {
        guard let ip = localIPv4() else { return nil }
        let path = (stream?.path ?? "").lowercased()
        let progressive = [".mp4", ".mkv", ".webm", ".mov", ".avi"].contains { path.hasSuffix($0) }
        return "http://\(ip):\(httpPort)/stream.\(progressive ? "mp4" : "m3u8")"
    }

    /// What a request the site turned down is answered with. Its error page must
    /// not go out as though it were the video: a receiver then blames the format.
    private static func refusal(_ upstream: Int) -> HttpResponse {
        let status: Int
        switch upstream {
        case 416: status = 416
        case 404, 410: status = 404
        case 400..<500: status = 403
        default: status = 503
        }
        var headers = cors
        headers["Content-Length"] = "0"
        return .raw(status, "Refused", headers, nil)
    }

    private func routeHTTP() {
        // Ahead of the routes rather than among them: the router lets a
        // variable win over a name, so a `/:pin` route would answer `/ping`.
        if let web {
            http.middleware.append { web.serve($0.path) }
        }
        http["/ping"] = { _ in .ok(.text("pong")) }

        // The stream itself. Both paths serve the same thing; only the extension
        // differs, and the TV picks its demuxer from it.
        let serveStream: (HttpRequest) -> HttpResponse = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let url = self.streamURL else { return .notFound }
            // A master we built ourselves: no upstream fetch, no rewriting.
            if let master = self.masterOverride {
                return Self.playlist(Data(master.utf8))
            }
            // A video out of the library is on this phone's disk, not behind a
            // CDN. It has no headers to replay and must never be read whole
            // into memory — a holiday clip is gigabytes.
            if url.isFileURL {
                return self.serveLocalFile(url, range: request.headers["range"])
            }
            if request.path.hasSuffix(".mp4") {
                return self.relayFile(
                    url, range: request.headers["range"], headOnly: request.method.uppercased() == "HEAD"
                )
            }
            return self.serve(url, range: request.headers["range"], rewrite: true)
        }
        http["/stream.m3u8"] = serveStream
        http["/stream.mp4"] = serveStream

        // Sub-playlists and segments from a rewritten playlist. Split by role:
        // only `/pl/` is re-parsed, so a segment is never scanned as a playlist.
        http["/pl/:id"] = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let id = request.params[":id"], let url = self.target(id)
            else { return .notFound }
            return self.serve(url, range: nil, rewrite: true)
        }
        http["/seg/:id"] = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let id = request.params[":id"], let url = self.target(id)
            else { return .notFound }
            return self.serve(url, range: request.headers["range"], rewrite: false)
        }

        // Playlists and segments this phone builds rather than forwards.
        //
        // Its own route because nothing here is a proxy: `/pl/` and `/seg/`
        // hand on what upstream said, while these are assembled from two
        // upstream objects and exist at no address but this one.
        http["/sub/:name"] = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let name = request.params[":name"],
                  let index = Int(name.replacingOccurrences(of: ".vtt", with: "")),
                  self.subtitleFiles.indices.contains(index)
            else { return .notFound }
            let data = self.subtitleFiles[index]
            var headers = Self.cors
            headers["Content-Type"] = "text/vtt; charset=utf-8"
            headers["Content-Length"] = "\(data.count)"
            return .raw(200, "OK", headers) { try $0.write(data) }
        }

        http["/local/:token/:name"] = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let stream = self.localStream, let name = request.params[":name"],
                  stream.token == request.params[":token"], let ip = Self.localIPv4()
            else { return .notFound }
            if name == "index.m3u8" {
                return Self.playlist(Data(stream.playlist(root: "http://\(ip):\(Self.httpPort)/\(stream.path)").utf8))
            }
            guard let number = Int(name.replacingOccurrences(of: ".ts", with: "")),
                  let data = stream.segment(number)
            else {
                self.onProxyRequest?("local \(name) FAILED", 500, 0)
                return .notFound
            }
            self.onProxyRequest?("local \(name)", 200, data.count)
            var headers = Self.cors
            headers["Content-Type"] = "video/mp2t"
            headers["Content-Length"] = "\(data.count)"
            return .raw(200, "OK", headers) { try $0.write(data) }
        }

        http["/mux/:name"] = { [weak self] request in
            if request.method.uppercased() == "OPTIONS" { return Self.preflight }
            guard let self, let name = request.params[":name"],
                  let session = self.remux, let ip = Self.localIPv4()
            else { return .notFound }
            return self.serveMuxed(name, session: session, root: "http://\(ip):\(Self.httpPort)")
        }
    }

    /// `v<variant>.m3u8` for a playlist, `<variant>-<number>.ts` for a segment.
    private func serveMuxed(
        _ name: String, session: CastRemux.Session, root: String
    ) -> HttpResponse {
        if name.hasPrefix("v"), name.hasSuffix(".m3u8"),
           let variant = Int(name.dropFirst().dropLast(5)) {
            guard let text = session.playlist(variant: variant, root: root) else { return .notFound }
            onProxyRequest?("muxed playlist \(variant)", 200, text.utf8.count)
            return Self.playlist(Data(text.utf8))
        }

        let parts = name.replacingOccurrences(of: ".ts", with: "").split(separator: "-")
        guard parts.count == 2, let variant = Int(parts[0]), let number = Int(parts[1])
        else { return .notFound }
        guard let data = session.segment(variant: variant, number: number) else {
            // Worth reporting rather than swallowing: this is the one failure
            // that means the phone could not reach the CDN mid-film, which
            // looks from the sofa exactly like the television giving up.
            onProxyRequest?("mux \(name) FAILED", 502, 0)
            return .internalServerError
        }
        // No `Accept-Ranges`. A muxed segment exists only as a whole — there is
        // nothing to seek within and no stable byte offsets to honour — and
        // claiming ranges we would then ignore is worse than not offering them.
        var headers = Self.cors
        headers["Content-Type"] = "video/mp2t"
        headers["Content-Length"] = "\(data.count)"
        onProxyRequest?("mux \(name)", 200, data.count)
        return .raw(200, "OK", headers) { try $0.write(data) }
    }

    private func target(_ id: String) -> URL? {
        let key = id.contains(".") ? String(id.prefix(while: { $0 != "." })) : id
        lock.lock(); defer { lock.unlock() }
        return targets[key]
    }

    /// Fetches upstream with the captured headers and returns it to the TV,
    /// rewriting playlist URIs back through here so segment requests carry the
    /// headers too. Without that the TV fetches segments bare and gets 403.
    private func serve(_ url: URL, range: String?, rewrite: Bool) -> HttpResponse {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        // Never range a playlist: we answer it whole and rewritten, so asking
        // upstream for a slice would return a 206 we then serve as a 200 — with
        // a truncated body the TV parses as a short playlist and stalls on.
        if let range, !rewrite { request.setValue(range, forHTTPHeaderField: "Range") }

        var body: Data?
        var mime: String?
        var status = 200
        var contentRange: String?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            defer { done.signal() }
            body = data
            let http = response as? HTTPURLResponse
            mime = http?.value(forHTTPHeaderField: "Content-Type") ?? response?.mimeType
            status = http?.statusCode ?? 200
            contentRange = http?.value(forHTTPHeaderField: "Content-Range")
        }.resume()
        _ = done.wait(timeout: .now() + 35)

        guard var data = body else {
            onProxyRequest?(url.lastPathComponent, 503, 0)
            return Self.refusal(503)
        }
        guard status < 400 else {
            onProxyRequest?(url.lastPathComponent, status, 0)
            return Self.refusal(status)
        }

        if rewrite, isPlaylist(url: url, mime: mime, body: data),
           let text = String(data: data, encoding: .utf8) {
            data = Data(rewritePlaylist(text, base: url).utf8)
            onProxyRequest?("playlist \(url.lastPathComponent)", status, data.count)
            return Self.playlist(data)
        }

        // Whole-body only: stripping bytes would invalidate the offsets a ranged
        // response was answered with.
        let out = range == nil ? StreamProxy.stripDecoyHeader(data) : data
        var responseHeaders = Self.cors
        responseHeaders.merge([
            "Content-Type": mime ?? "application/octet-stream",
            "Accept-Ranges": "bytes",
            // Required. A `.raw` response sets no length itself, so without this
            // the TV cannot tell where the body ends: ExoPlayer reads until the
            // socket closes and sits on "loading" forever rather than handing the
            // segment to its demuxer. NanoHTTPD sets it for free on Android,
            // which is why the same protocol works there.
            "Content-Length": "\(out.count)",
        ]) { _, new in new }
        contentRange.map { responseHeaders["Content-Range"] = $0 }
        onProxyRequest?(url.lastPathComponent, status, out.count)
        return .raw(status, status == 206 ? "Partial Content" : "OK", responseHeaders) { writer in
            try writer.write(out)
        }
    }

    /// Passes a whole video file on as it arrives, ranges and all.
    ///
    /// `serve` reads a response to the end before answering, which is right for
    /// a playlist or a segment and hopeless for a film: nothing would start
    /// until gigabytes were in memory, and a seek would start again from zero.
    private func relayFile(_ url: URL, range: String?, headOnly: Bool) -> HttpResponse {
        let upstream = UpstreamStream(url: url, headers: headers, range: range)
        guard upstream.waitForResponse() else {
            let status = upstream.refusedStatus
            upstream.cancel()
            onProxyRequest?(url.lastPathComponent, status, 0)
            return Self.refusal(status)
        }
        let head = upstream.read(atLeast: 16)
        // Named like a file and a playlist all the same.
        if isPlaylist(url: url, mime: upstream.mime, body: head) {
            upstream.cancel()
            return serve(url, range: nil, rewrite: true)
        }

        var out = Self.cors
        out["Content-Type"] = upstream.mime ?? "video/mp4"
        out["Accept-Ranges"] = "bytes"
        if let range = upstream.contentRange { out["Content-Range"] = range }
        if let length = upstream.contentLength {
            out["Content-Length"] = "\(length)"
        } else {
            out["Connection"] = "close"
        }
        let status = upstream.status
        onProxyRequest?(url.lastPathComponent, status, upstream.contentLength ?? 0)
        let phrase = status == 206 ? "Partial Content" : "OK"
        let run = self.run
        if headOnly {
            upstream.cancel()
            return .raw(status, phrase, out, nil)
        }
        return .raw(status, phrase, out) { writer in
            // Throws when the screen hangs up, which is how a seek or a stop
            // ends the transfer instead of downloading on.
            defer { upstream.cancel() }
            try writer.write(head)
            while let chunk = upstream.next() {
                try run.check()
                try writer.write(chunk)
            }
        }
    }

    /// Streams a file off this phone's disk to the TV, honouring byte ranges.
    ///
    /// Separate from `serve` on purpose. That one proxies a remote stream: it
    /// fetches through `URLSession`, replays captured headers, and buffers the
    /// whole body so a playlist can be rewritten. None of that applies here,
    /// and the buffering would be fatal — a player seeks by asking for ranges
    /// of a file that can be several gigabytes.
    private func serveLocalFile(_ url: URL, range: String?) -> HttpResponse {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
              let handle = try? FileHandle(forReadingFrom: url)
        else {
            onProxyRequest?(url.lastPathComponent, 404, 0)
            return .notFound
        }
        let total = size.int64Value
        var start: Int64 = 0
        var end = total - 1
        var status = 200

        // "bytes=START-" or "bytes=START-END". An open end means "to the end of
        // the file", which is what a player asks for when it starts.
        if let range, range.hasPrefix("bytes=") {
            let spec = range.dropFirst(6).trimmingCharacters(in: .whitespaces)
            let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
            let first = parts.first.map(String.init) ?? ""
            let second = parts.count > 1 ? String(parts[1]) : ""

            if first.isEmpty, let suffix = Int64(second), suffix > 0 {
                // "bytes=-N" is the LAST N bytes, not the first N. This is how
                // a player reads the `moov` atom, which QuickTime writes at the
                // end of the file — and `moov` is the index it seeks with.
                //
                // Read as an ordinary range it returned the *start* of the file
                // under a 200, so the player got bytes it could not parse,
                // retried, and sat loading for ever. That is the whole of the
                // "seek backwards and it hangs" bug: seeking is when the index
                // is needed.
                start = max(0, total - suffix)
                end = total - 1
                status = 206
            } else if let value = Int64(first) {
                start = max(0, min(value, total - 1))
                status = 206
                if let value = Int64(second), value >= start {
                    end = min(value, total - 1)
                }
            }
        }

        let length = max(0, end - start + 1)
        var headers = [
            // A browser goes by the type, and knows an .m4v only as an MP4.
            "Content-Type": web != nil && url.pathExtension.lowercased() == "m4v"
                ? "video/mp4" : Self.mimeType(for: url),
            "Accept-Ranges": "bytes",
            "Content-Length": "\(length)",
        ]
        if status == 206 {
            headers["Content-Range"] = "bytes \(start)-\(end)/\(total)"
        }
        onProxyRequest?("file \(url.lastPathComponent)", status, Int(length))

        let run = self.run
        return .raw(status, status == 206 ? "Partial Content" : "OK", headers) { writer in
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(start))
            // A chunk at a time, so memory stays flat however long the video is.
            var remaining = length
            while remaining > 0 {
                let want = Int(min(remaining, 256 * 1024))
                guard let chunk = try handle.read(upToCount: want), !chunk.isEmpty else { break }
                try run.check()
                try writer.write(chunk)
                remaining -= Int64(chunk.count)
            }
        }
    }

    /// What the TV should expect, from the extension. The receiver picks its
    /// demuxer from this, and a phone's own recordings are QuickTime.
    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mov", "qt": return "video/quicktime"
        case "m4v": return "video/x-m4v"
        case "mkv": return "video/x-matroska"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        case "3gp": return "video/3gpp"
        default: return "video/mp4"
        }
    }

    private func isPlaylist(url: URL, mime: String?, body: Data) -> Bool {
        if body.starts(with: Array("#EXTM3U".utf8)) { return true }
        if url.path.lowercased().hasSuffix(".m3u8") { return true }
        return (mime ?? "").contains("mpegurl")
    }

    /// Points every URI in a playlist back at this server: sub-playlists to
    /// `/pl/`, everything else (segments, keys, init sections) to `/seg/`.
    ///
    /// **What something is comes from where it sits, not from its name.** A URI
    /// on its own line after `#EXT-X-STREAM-INF` is a variant playlist and a
    /// `TYPE=AUDIO` rendition's URI is a media playlist — the specification
    /// allows nothing else in either position — and both are routinely served
    /// with an extension that says otherwise. `.txt` is common; so is none at
    /// all. Deciding by `.m3u8` in the URI sent those to `/seg/`, where they
    /// were handed to the television unrewritten, and every segment inside them
    /// then resolved against this server and 404'd.
    ///
    /// `.m3u8` in the name is still believed where position cannot say — a
    /// subtitle rendition, which may be a playlist or may be a WebVTT file.
    private func rewritePlaylist(_ text: String, base: URL) -> String {
        guard let ip = Self.localIPv4() else { return text }
        let root = "http://\(ip):\(Self.httpPort)"

        func proxied(_ raw: String, playlist: Bool) -> String {
            guard let absolute = URL(string: raw, relativeTo: base)?.absoluteURL else { return raw }
            let id = register(absolute)
            // Keep an extension on segments: some players choose a parser by it.
            let suffix = playlist ? ".m3u8" : (absolute.pathExtension.isEmpty ? "" : ".\(absolute.pathExtension)")
            return "\(root)/\(playlist ? "pl" : "seg")/\(id)\(suffix)"
        }

        var out: [String] = []
        /// Set by `#EXT-X-STREAM-INF`, consumed by the URI line under it.
        var expectingVariant = false

        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                out.append(line)
                continue
            }
            if trimmed.hasPrefix("#") {
                if trimmed.hasPrefix("#EXT-X-STREAM-INF") { expectingVariant = true }
                let upper = trimmed.uppercased()
                let isAudioRendition = upper.hasPrefix("#EXT-X-MEDIA:") && upper.contains("TYPE=AUDIO")
                // URI="…" carries renditions and keys — absolutise those too, or
                // the TV resolves them against this server and 404s.
                guard let range = trimmed.range(of: "URI=\"") else {
                    out.append(line)
                    continue
                }
                let rest = trimmed[range.upperBound...]
                guard let end = rest.firstIndex(of: "\"") else {
                    out.append(line)
                    continue
                }
                let uri = String(rest[..<end])
                let isPlaylist = isAudioRendition || uri.lowercased().contains(".m3u8")
                out.append(trimmed.replacingOccurrences(
                    of: "URI=\"\(uri)\"",
                    with: "URI=\"\(proxied(uri, playlist: isPlaylist))\""
                ))
                continue
            }
            let isPlaylist = expectingVariant || trimmed.lowercased().contains(".m3u8")
            expectingVariant = false
            out.append(proxied(trimmed, playlist: isPlaylist))
        }
        return out.joined(separator: "\n")
    }

    /// An address on this phone for something upstream, fetched with the
    /// stream's headers. For a poster a browser could not load by itself.
    func relayURL(for url: URL) -> String? {
        guard let ip = Self.localIPv4() else { return nil }
        return "http://\(ip):\(Self.httpPort)/seg/\(register(url))"
    }

    private func register(_ url: URL) -> String {
        let key = url.absoluteString
        lock.lock(); defer { lock.unlock() }
        if let existing = targetIDs[key] { return existing }
        counter += 1
        let id = String(counter, radix: 36)
        targets[id] = url
        targetIDs[key] = id
        return id
    }

    // MARK: local address

    /// The address a TV can reach this phone on. Bonjour resolves this too, but
    /// the proxy URLs we hand the TV have to embed it literally.
    ///
    /// Nil on mobile data or a VPN alone: those have addresses, and no
    /// television can reach any of them.
    static func localIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var best: (order: Int, address: String)?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let raw = ptr.pointee.ifa_addr, raw.pointee.sa_family == UInt8(AF_INET),
                  let order = rank(String(cString: ptr.pointee.ifa_name)),
                  order < (best?.order ?? Int.max)
            else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(raw, socklen_t(raw.pointee.sa_len),
                              &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
            else { continue }

            let address = String(cString: host)
            // Self-assigned: a cable to a computer, or Wi-Fi still connecting.
            guard !address.hasPrefix("169.254.") else { continue }
            best = (order, address)
        }
        return best?.address
    }

    /// How likely an interface is to be the one a TV is on, lowest first. Nil
    /// for the ones no TV is ever on: mobile data, VPNs, AirDrop.
    static func rank(_ interface: String) -> Int? {
        if interface == "en0" { return 0 }              // Wi-Fi
        if interface.hasPrefix("bridge") { return 1 }   // Personal Hotspot
        if interface.hasPrefix("en") { return 2 }       // a wired adapter
        return nil
    }

    /// Whether an address is a home network's, which is all the pairing site
    /// will send a browser to.
    static func isPrivate(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
            || (parts[0] == 172 && (16...31).contains(parts[1]))
    }
}
