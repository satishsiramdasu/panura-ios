import Foundation
import UIKit

/// Drives PanuraCast: brings the server up, tracks whether a TV is on the other
/// end, sends streams, and relays transport commands.
///
/// "Connected" here has two distinct meanings, and conflating them is the usual
/// source of a UI that lies. `isAdvertising` means our server is up and we are
/// discoverable; `isTVConnected` means a TV has actually opened its socket.
/// Only the second one means a cast will go anywhere.
@MainActor
final class PanuraCastManager: ObservableObject {
    static let shared = PanuraCastManager()

    /// Bonjour has actually published us. Driven by the listener's own state —
    /// never assumed, because a failed publish is invisible otherwise.
    @Published private(set) var isAdvertising = false
    /// Sockets are bound. Casting needs this; being discoverable is separate.
    @Published private(set) var isServerRunning = false
    @Published private(set) var isTVConnected = false
    @Published private(set) var connectedTVName = ""
    @Published private(set) var isCasting = false
    @Published private(set) var streamTitle = ""
    /// "direct" (TV fetches the CDN itself, phone may leave the network) or
    /// "proxy" (every byte goes through this device).
    @Published private(set) var mode = ""
    @Published private(set) var playback = PanuraPlayback()

    /// Why a Chromecast cast is coming from this phone rather than the CDN, or
    /// nil when the television fetches it itself. Panura's own receiver says
    /// the same thing with `mode`.
    @Published private(set) var chromecastRelay: PhoneRelay?
    /// Set when the server could not bind or Bonjour refused to publish — nearly
    /// always the local-network permission.
    @Published private(set) var lastError: String?
    /// Newest first: status, size and what was fetched, for each request the TV
    /// made. Empty while casting means the TV never asked this device for
    /// anything — a different fault from asking and being refused.
    @Published private(set) var proxyLog: [String] = []

    /// Skip the direct probe and always serve through this phone. Direct mode is
    /// judged from what the CDN tells *us*, which cannot account for everything
    /// the TV's player will refuse — this is the escape hatch when a stream is
    /// detected fine, casts as direct, and then never starts on the TV.
    ///
    /// Persisted by hand rather than with `@AppStorage`: that lives in SwiftUI,
    /// and a model has no business importing it.
    /// Spelled with the concrete type, not `Self`: a stored property initializer
    /// on a class cannot reference the covariant `Self`.
    @Published var forceProxy =
        UserDefaults.standard.bool(forKey: PanuraCastManager.forceProxyKey) {
        didSet {
            UserDefaults.standard.set(forceProxy, forKey: PanuraCastManager.forceProxyKey)
        }
    }

    fileprivate static let forceProxyKey = "cast_force_proxy"

    private let server = PanuraCastServer()

    /// Numbers each log line. The list is keyed by its text, and two identical
    /// entries — the same segment fetched twice, the same probe verdict on a
    /// re-cast — would otherwise collide.
    private var logSequence = 0

    /// Newest-first, capped. Every route the cast could have taken writes here.
    private func log(_ line: String) {
        logSequence += 1
        proxyLog.insert("\(logSequence).  \(line)", at: 0)
        if proxyLog.count > 12 { proxyLog.removeLast() }
    }

    /// URL of the cast in flight. The direct-cast watchdog compares against this
    /// so a stall never downgrades a stream the user has since replaced.
    private(set) var castID = ""

    /// What to re-send if the current direct cast turns out not to play. Held
    /// only while a direct cast is outstanding.
    private var pendingDirect: (item: MediaItem, proxyURL: String)?

    private init() {
        server.onMessage = { [weak self] message in
            Task { @MainActor in self?.handle(message) }
        }
        server.onClientCountChanged = { [weak self] count in
            Task { @MainActor in self?.clientCountChanged(count) }
        }
        server.onProxyRequest = { [weak self] what, status, bytes in
            Task { @MainActor in
                let size = bytes >= 1024 ? "\(bytes / 1024) KB" : "\(bytes) B"
                self?.log("\(status)  \(size)  \(what)")
            }
        }
        // Sockets and the Bonjour registration do not survive suspension. On
        // return the listener is dead, and `start()` would early-return on
        // isServerRunning and never republish — the phone believes it is
        // discoverable while the TV can no longer see it.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.republishIfStale() }
        }
        server.onAdvertisingChanged = { [weak self] advertising, error in
            Task { @MainActor in
                guard let self else { return }
                self.isAdvertising = advertising
                if let error {
                    self.lastError = error
                } else if advertising {
                    self.lastError = nil
                }
            }
        }
    }

    // MARK: connection

    /// Starts advertising. Idempotent — casting calls this first, so the user
    /// never has to "connect" before picking a video.
    func start() {
        if isServerRunning {
            // Healthy: nothing to do. Stale (sockets up, advertisement gone —
            // typically after suspension): tear down and rebuild, or the retry
            // button and the foreground check would both be no-ops.
            guard !isAdvertising else { return }
            server.stop()
            isServerRunning = false
        }
        if server.start() {
            isServerRunning = true
            // isAdvertising is NOT set here — it follows the listener going ready.
            // Announce ourselves to whoever is already listening.
            var hello = CastMessage(type: "hello")
            hello.deviceName = UIDevice.current.name
            server.send(hello)
        } else {
            lastError = "Could not start the cast server. Check that Panura has "
                + "local network access in Settings."
        }
    }

    /// Rebuilds the server when it is nominally up but no longer advertising.
    /// Cheap when healthy: a live advertisement short-circuits it.
    private func republishIfStale() {
        guard isServerRunning, !isAdvertising else { return }
        start()   // start() itself rebuilds a stale server
    }

    func stop() {
        server.send(CastMessage(type: "stop"))
        server.stop()
        isAdvertising = false
        isServerRunning = false
        isTVConnected = false
        connectedTVName = ""
        isCasting = false
        mode = ""
        streamTitle = ""
        playback = PanuraPlayback()
    }

    /// Stops what is playing but stays discoverable, so the next cast needs no
    /// rediscovery on the TV.
    func stopStream() {
        server.send(CastMessage(type: "stop"))
        isCasting = false
        streamTitle = ""
        mode = ""
        castID = ""
        pendingDirect = nil
        playback = PanuraPlayback()
    }

    // MARK: casting

    /// Sends a video out of this phone's library to the TV.
    ///
    /// No probe and no direct mode: there is no CDN to ask, and nothing on the
    /// network can reach a file on this device except through this app's own
    /// server. So it is always proxied, and the phone has to stay on the
    /// network and awake for as long as it is playing — which is the one real
    /// cost of casting something local.
    /// Starts the HTTP server and points it at a local file, for a Chromecast
    /// cast that does not otherwise touch PanuraCast. Returns whether the TV
    /// will be able to fetch it.
    func startServerForLocalFile(_ file: URL) -> Bool {
        start()
        guard isServerRunning else { return false }
        server.streamURL = file
        server.headers = [:]
        server.masterOverride = nil
        server.remux = nil
        server.localStream = nil
        chromecastRelay = .file
        return true
    }

    /// Starts the HTTP server and points it at a playlist built on this phone,
    /// for a Chromecast that cannot play the original's alternate audio. See
    /// `CastAudioMaster`.
    ///
    /// `base` is the real master's address. It decides the proxy URL's
    /// extension — the television picks its demuxer from that — and nothing
    /// else, because the playlist being served names absolute upstream URLs
    /// and the server is never asked for anything but the playlist.
    func startServerForMaster(_ master: String, base: URL) -> Bool {
        start()
        guard isServerRunning else { return false }
        server.streamURL = base
        server.headers = [:]
        server.masterOverride = master
        server.remux = nil
        server.localStream = nil
        // A kilobyte, once: the television fetches the film itself.
        chromecastRelay = nil
        return true
    }

    /// Starts the HTTP server for a stream whose audio this phone is folding
    /// into its video. See `CastRemux`.
    ///
    /// Unlike `startServerForMaster` this leaves the phone serving the film
    /// rather than a playlist, so the server has to stay up and on the network
    /// until the television is finished. `base` still decides the proxy URL's
    /// extension, and the master served at it points every variant back here.
    func startServerForRemux(_ session: CastRemux.Session) -> Bool {
        start()
        guard isServerRunning, let ip = PanuraCastServer.localIPv4() else { return false }
        server.streamURL = session.original.url
        server.headers = session.headers
        server.remux = session
        server.localStream = nil
        server.masterOverride = session.master(root: "http://\(ip):\(PanuraCastServer.httpPort)")
        chromecastRelay = .muxing
        return true
    }

    /// Starts the HTTP server as a plain forwarder for `item`, with the
    /// phone's own headers.
    ///
    /// For a stream gated by something a television cannot send. Nothing is
    /// rebuilt — the playlist is rewritten so segment requests come back
    /// through here, and each is fetched with the full header set, which is the
    /// one this device used to obtain whatever the gate wants.
    ///
    /// `item.headers`, not `castHeaders`: the narrowing exists to keep a
    /// cookie off a *second* device, and this is the first one.
    func startServerForProxy(_ item: MediaItem) -> Bool {
        start()
        guard isServerRunning else { return false }
        server.streamURL = item.url
        server.headers = item.headers.isEmpty ? item.castHeaders : item.headers
        server.masterOverride = nil
        server.remux = nil
        server.localStream = nil
        chromecastRelay = .forwarding
        return true
    }

    /// Starts the HTTP server for a file cut into segments as the TV asks, and
    /// returns its playlist's address. See `LocalStream`.
    func startServerForLocalStream(_ stream: LocalStream) -> URL? {
        start()
        guard isServerRunning, let ip = PanuraCastServer.localIPv4() else { return nil }
        server.streamURL = nil
        server.headers = [:]
        server.masterOverride = nil
        server.remux = nil
        server.localStream = stream
        chromecastRelay = .file
        return URL(string: "http://\(ip):\(PanuraCastServer.httpPort)/local/index.m3u8")
    }

    /// Drops a muxing session, and with it the segments it is holding.
    ///
    /// Called when a cast ends as well as when one begins: the cache is a few
    /// megabytes of somebody else's film, and there is no reason for it to
    /// outlive the viewing.
    /// Fetches each subtitle on this phone, converts it to WebVTT and serves
    /// it, returning the address a Chromecast can load it from.
    ///
    /// Read once, at the start of the cast, so a subtitle needs the phone only
    /// for a moment — unlike a muxed film, this survives the phone locking.
    func serveSubtitles(
        _ tracks: [SubtitleTrack], headers: [String: String]
    ) async -> [(track: SubtitleTrack, url: URL)] {
        server.subtitleFiles = []
        guard !tracks.isEmpty else { return [] }
        start()
        guard isServerRunning, let ip = PanuraCastServer.localIPv4() else { return [] }
        let encoding = UserDefaults.standard.string(forKey: "subtitle_encoding") ?? ""
        var parsed: [(track: SubtitleTrack, cues: [SubtitleCue])] = []
        for track in tracks.prefix(8) {
            guard let data = await Self.subtitleData(track.url, headers: headers) else { continue }
            let cues = await Task.detached { SubtitleParser.cues(from: data, encoding: encoding) }.value
            if !cues.isEmpty { parsed.append((track, cues)) }
        }
        return publishSubtitles(parsed, ip: ip)
    }

    /// Serves subtitles that are already cues — lifted out of a local file —
    /// the same way. Replaces whatever was being served.
    func serveSubtitles(cues items: [(track: SubtitleTrack, cues: [SubtitleCue])]) -> [(track: SubtitleTrack, url: URL)] {
        server.subtitleFiles = []
        guard !items.isEmpty else { return [] }
        start()
        guard isServerRunning, let ip = PanuraCastServer.localIPv4() else { return [] }
        return publishSubtitles(items, ip: ip)
    }

    private func publishSubtitles(
        _ items: [(track: SubtitleTrack, cues: [SubtitleCue])], ip: String
    ) -> [(track: SubtitleTrack, url: URL)] {
        var files: [Data] = []
        var served: [(track: SubtitleTrack, url: URL)] = []
        for item in items {
            guard let url = URL(string: "http://\(ip):\(PanuraCastServer.httpPort)/sub/\(files.count).vtt")
            else { continue }
            files.append(Data(Self.webVTT(item.cues).utf8))
            served.append((item.track, url))
        }
        server.subtitleFiles = files
        return served
    }

    private static func subtitleData(_ url: URL, headers: [String: String]) async -> Data? {
        if url.isFileURL { return try? Data(contentsOf: url) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              ((response as? HTTPURLResponse)?.statusCode ?? 200) < 400
        else { return nil }
        return data
    }

    static func webVTT(_ cues: [SubtitleCue]) -> String {
        func stamp(_ seconds: Double) -> String {
            let ms = Int((max(0, seconds) * 1000).rounded())
            return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        var out = "WEBVTT\n\n"
        for cue in cues.sorted(by: { $0.start < $1.start }) where cue.end > cue.start {
            let text = cue.text
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            out += "\(stamp(cue.start)) --> \(stamp(cue.end))\n\(text)\n\n"
        }
        return out
    }

    func clearRemux() {
        chromecastRelay = nil
        guard isServerRunning else { return }
        server.remux = nil
        server.localStream = nil
    }

    func castLocal(file: URL, title: String) {
        start()
        guard isServerRunning else { return }

        server.streamURL = file
        // Nothing to replay: the file is on disk, not behind a gate.
        server.headers = [:]
        server.masterOverride = nil
        server.remux = nil
        server.localStream = nil
        guard let proxy = PanuraCastServer.proxyURL(for: file) else {
            lastError = "No Wi-Fi address — the TV has no way to reach this device."
            return
        }

        isCasting = true
        streamTitle = title
        castID = file.absoluteString
        mode = "proxy"
        pendingDirect = nil

        // Nonce, for the same reason as a stream: the TV keys its player on the
        // URL, and every local video arrives at the same /stream.mp4.
        let proxyURL = proxy + "?v=\(Int(Date().timeIntervalSince1970 * 1000))"
        var message = CastMessage(type: "stream")
        message.streamUrl = proxyURL
        message.proxyUrl = proxyURL
        message.title = title
        message.mode = "proxy"
        message.headers = [:]
        server.send(message)
        log("local file via phone: " + file.lastPathComponent)
    }

    /// Sends `item` to the TV, choosing direct or proxy the way Android does.
    ///
    /// Direct means the TV fetches the CDN itself and the phone can leave the
    /// network; proxy means every byte goes through this device. Direct is
    /// preferable whenever the CDN will accept the TV's request, so we probe
    /// first — and the probe must fail exactly where the TV would, or picking
    /// direct simply moves the rejection onto the TV.
    func cast(_ item: MediaItem) {
        start()
        guard isServerRunning else { return }

        server.streamURL = item.url
        // Untrimmed: the TV needs everything the page sent, and the proxy must
        // fetch on the same terms the TV would.
        server.headers = item.castHeaders
        // Panura's own receiver plays alternate audio perfectly well and has
        // its own track picker, so it gets the real playlist.
        server.masterOverride = nil
        server.remux = nil
        server.localStream = nil
        guard let proxy = PanuraCastServer.proxyURL(for: item.url) else {
            lastError = "No Wi-Fi address — the TV has no way to reach this device."
            return
        }

        isCasting = true
        streamTitle = item.title
        castID = item.url.absoluteString

        let skipProbe = forceProxy
        Task { [weak self] in
            let probe = skipProbe
                ? Probe(headers: nil, reason: "forced by the always-proxy setting")
                : await Self.probeDirect(item.url, headers: item.castHeaders)
            let direct = probe.headers
            guard let self else { return }
            // Why this cast went the way it did. Without it "via phone" is a
            // verdict with no evidence, and the three routes to it — the decoy
            // check, a refused probe, the toggle — are indistinguishable.
            self.log((direct == nil ? "via phone: " : "direct: ") + probe.reason)
            if let direct {
                // The TV sends exactly these and nothing else. When a direct cast
                // that probed clean still stalls, this line against Android's
                // "Cast mode: Direct → … (headers=…)" is what names the difference.
                self.log("TV sends: " + direct.keys.sorted().joined(separator: ", "))
            }

            // Nonce: the TV keys its player on the URL, so replacing a stream
            // needs a distinct one or it will not reload.
            let proxyURL = proxy + "?v=\(Int(Date().timeIntervalSince1970 * 1000))"

            var message = CastMessage(type: "stream")
            message.streamUrl = direct == nil ? proxyURL : item.url.absoluteString
            message.proxyUrl = proxyURL
            message.title = item.title
            message.mode = direct == nil ? "proxy" : "direct"
            message.headers = direct ?? [:]
            message.subtitles = item.subtitles.filter { !$0.isImage }.map {
                CastSubtitle(url: $0.url.absoluteString, label: $0.label, lang: $0.language)
            }
            // Always the full captured set, never the trimmed one — the subtitle
            // host is usually a different origin from the video CDN and often
            // wants the opposite headers.
            message.subtitleHeaders = item.castHeaders
            message.poster = Self.posterString(item)
            self.log("Cast poster: " + (message.poster.isEmpty ? "none" : message.poster))

            self.server.send(message)
            self.mode = direct == nil ? "proxy" : "direct"
            if direct != nil {
                // Kept so the TV's own error report can trigger the same fallback
                // the watchdog would, without waiting out its grace period.
                self.pendingDirect = (item, proxyURL)
                self.watchDirectCast(item, proxyURL: proxyURL)
            } else {
                self.pendingDirect = nil
            }
        }
    }

    /// Re-sends through the proxy if a direct cast never starts.
    ///
    /// Predicting what the TV will refuse does not work: the phone can only ask
    /// the CDN what *it* will serve, and a CDN can answer a probe perfectly while
    /// the TV's player rejects what arrives — a decoy-prefixed segment being the
    /// case in hand. The TV reports its own position, so stop guessing and watch
    /// it: no progress within the grace period means direct failed, whatever the
    /// reason, and the proxy path is known to work.
    private func watchDirectCast(_ item: MediaItem, proxyURL: String) {
        let expected = item.url.absoluteString
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, self.castID == expected else { return }
            self.fallBackToProxy(item, proxyURL: proxyURL, why: "direct stalled after 12s")
        }
    }

    /// Re-sends the current cast through this phone. Safe to call twice — the
    /// mode check makes the second one a no-op.
    private func fallBackToProxy(_ item: MediaItem, proxyURL: String, why: String) {
        guard isCasting,
              mode == "direct",
              castID == item.url.absoluteString,
              playback.positionMs == 0,
              !playback.isPlaying
        else { return }

        var message = CastMessage(type: "stream")
        message.streamUrl = proxyURL
        message.proxyUrl = proxyURL
        message.title = item.title
        message.mode = "proxy"
        message.subtitles = item.subtitles.filter { !$0.isImage }.map {
            CastSubtitle(url: $0.url.absoluteString, label: $0.label, lang: $0.language)
        }
        message.subtitleHeaders = item.castHeaders
        message.poster = Self.posterString(item)
        server.send(message)
        mode = "proxy"
        log("\(why) — retrying through this phone")
    }

    /// The page's poster as the TV is told it: http(s) only, "" otherwise.
    private static func posterString(_ item: MediaItem) -> String {
        guard !item.isLocal, let url = item.thumbnailURL,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return "" }
        return url.absoluteString
    }

    /// The probe's verdict and, in plain words, what decided it.
    private struct Probe {
        /// Headers the TV should send, or nil when only the proxy will do.
        let headers: [String: String]?
        let reason: String
    }

    /// Returns the header set the CDN accepts for a TV-side fetch, or nil when it
    /// won't serve one at all. Tries the captured headers, then a set with
    /// Referer/Origin/Sec-Fetch removed — some CDNs reject a Referer they didn't
    /// issue, and those stream fine bare.
    private static func probeDirect(_ url: URL, headers: [String: String]) async -> Probe {
        // HEAD only, and never a GET — the probe must not *consume* the stream.
        //
        // Walking the playlist down to a segment looked like the more thorough
        // check, and it cost us direct mode outright: these tokens bind to the
        // first client that actually fetches them, so the phone's own probe
        // claimed the URL and the TV was then answered with `HTTP 200
        // "security error"` no matter which headers it sent. Android has always
        // done a single HEAD (CastManager.tryDirectCast) and casts the same sites
        // direct without trouble.
        //
        // Nothing is lost by not predicting: the TV now reports a playback
        // failure the moment it happens, so anything this cannot foresee — a
        // decoy-prefixed segment, a gated chunk — falls back to the proxy in
        // about two seconds rather than being guessed at from the wrong device.
        let full = await head(url, headers: headers)
        if let full, (200...299).contains(full) {
            return Probe(headers: headers, reason: "CDN answered \(full) with the page's headers")
        }
        let stripped = headers.filter { key, _ in
            let k = key.lowercased()
            return k != "referer" && k != "origin" && !k.hasPrefix("sec-fetch")
        }
        guard stripped.count != headers.count else {
            return Probe(headers: nil, reason: "CDN refused the probe (\(describe(full)))")
        }
        let bare = await head(url, headers: stripped)
        if let bare, (200...299).contains(bare) {
            return Probe(headers: stripped, reason: "CDN answered \(bare) without Referer/Origin")
        }
        return Probe(
            headers: nil,
            reason: "CDN refused both probes (\(describe(full)) with headers, "
                + "\(describe(bare)) bare)")
    }

    private static func describe(_ status: Int?) -> String {
        guard let status else { return "no response" }
        return "HTTP \(status)"
    }

    /// The status the CDN gives this URL for a plain client with these headers,
    /// or nil when the request never completed.
    ///
    /// `HEAD` first, then a one-byte ranged `GET` if the server rejects the
    /// method. Plenty of CDNs answer 405/501 to HEAD while serving GET perfectly
    /// — treating those as a failure would proxy streams that the TV could fetch
    /// itself, tethering the phone for no reason.
    private static func head(_ url: URL, headers: [String: String]) async -> Int? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        guard http.statusCode == 405 || http.statusCode == 501 else { return http.statusCode }

        var ranged = URLRequest(url: url)
        ranged.timeoutInterval = 8
        for (key, value) in headers { ranged.setValue(value, forHTTPHeaderField: key) }
        ranged.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (_, rangedResponse) = try? await URLSession.shared.data(for: ranged),
              let rangedHTTP = rangedResponse as? HTTPURLResponse else { return nil }
        return rangedHTTP.statusCode
    }

    // MARK: transport

    func playPause() { control("playpause") }
    func play() { control("play") }
    func pause() { control("pause") }
    func seek(toMs ms: Int64) { control("seekTo", long: ms) }
    func seek(byMs ms: Int64) { control("seekBy", long: ms) }
    func setVolume(_ v: Float) { control("volume", float: v) }
    func selectAudioTrack(_ id: Int) { control("audioTrack", long: Int64(id)) }
    func selectSubtitleTrack(_ id: Int) { control("subtitleTrack", long: Int64(id)) }
    func disableSubtitles() { control("subtitleOff") }

    private func control(_ command: String, long: Int64 = 0, float: Float = 0) {
        guard isTVConnected else { return }
        var message = CastMessage(type: "control")
        message.command = command
        message.valueLong = long
        message.valueFloat = float
        server.send(message)
    }

    // MARK: inbound

    private func handle(_ message: CastMessage) {
        switch message.type {
        case "ping":
            server.send(CastMessage(type: "pong"))
        case "hello":
            connectedTVName = message.deviceName
        case "error":
            // The TV could not play what we sent. It is the only party that knows
            // this, and it knows within a second or two — the watchdog's 12s was
            // only ever a stand-in for being told.
            log("TV reports \(message.command.isEmpty ? "a playback error" : message.command)")
            if let pending = pendingDirect {
                fallBackToProxy(pending.item, proxyURL: pending.proxyURL, why: "TV refused direct")
            }
        case "status":
            playback = PanuraPlayback(
                positionMs: message.positionMs,
                durationMs: message.durationMs,
                isPlaying: message.isPlaying,
                isLive: message.isLive,
                volume: message.volume,
                audioTracks: message.audioTracks,
                subtitleTracks: message.subtitleTracks
            )
            // The receiver reports position and nothing else, so the end of a
            // video has to be read out of it. Without this the phone believed
            // a cast was still running long after the TV had finished, which
            // is why picking a second video kept asking whether to replace
            // something that was no longer playing.
            //
            // A second and a half of slack: the last status before the end
            // rarely lands exactly on the duration.
            if !playback.isLive, playback.durationMs > 0, !playback.isPlaying,
               playback.positionMs >= playback.durationMs - 1500 {
                isCasting = false
                streamTitle = ""
            }
        default:
            break
        }
    }

    private func clientCountChanged(_ count: Int) {
        isTVConnected = count > 0
        guard count > 0 else {
            connectedTVName = ""
            playback = PanuraPlayback()
            return
        }
        // Introduce ourselves on every connect, not just at start: a TV that
        // joins later has no other way to learn which phone it is paired with.
        var hello = CastMessage(type: "hello")
        hello.deviceName = UIDevice.current.name
        server.send(hello)
    }
}

/// Why a cast is being served from this phone.
enum PhoneRelay {
    /// The video only exists on this phone.
    case file
    /// Its sound arrives separately and this television cannot join the two,
    /// so the phone is combining them as it plays. See `CastRemux`.
    case muxing
    /// The site only lets this phone open it, so the phone passes it on.
    case forwarding

    var reason: String {
        switch self {
        case .file:
            return "This video is on your phone, so it plays from here."
        case .muxing:
            return "This TV can't play this video's separate audio track, so your phone is combining the video and audio as it plays."
        case .forwarding:
            return "This site only lets your phone open the video, so it is passing through your phone."
        }
    }
}
