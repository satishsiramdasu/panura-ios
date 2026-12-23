import Foundation
import Swifter

/// Local HTTP relay, used for two distinct reasons.
///
/// 1. Headers VLC cannot send. It manages referer/user-agent/cookie itself, but
///    a CDN checking `Origin` (or anything else we captured) would refuse it.
///    We hand VLC a `127.0.0.1` URL and fetch upstream with every header
///    verbatim — the same idea as the Android CastServer:8888 relay.
/// 2. Content type. Some CDNs serve an extensionless HLS playlist as
///    `text/plain`; libVLC picks its demuxer from MIME and extension, so it
///    never reaches the adaptive demuxer. Re-serving the playlist as
///    `application/vnd.apple.mpegurl` (with a `.m3u8` hint on the proxy URL)
///    is what makes such a stream playable at all.
///
/// Media is **streamed**, not buffered: bytes are written out as they arrive,
/// with a few megabytes in hand at most, and `Range` is passed through so
/// seeking still works. It used to read each response whole before answering —
/// fine for a playlist or a segment, fatal for a file: a gated 1 GB MKV
/// detected in the browser sat on the loading spinner for ever, while the same
/// URL pasted into Network stream (no headers, so no relay) played at once.
///
/// Playlists are still read whole, because they are rewritten, including
/// `URI="…"` attributes (EXT-X-KEY, EXT-X-MEDIA renditions): their URIs are
/// relative to a document that now lives on 127.0.0.1, so they must at minimum
/// be absolutised. They are pointed back at the relay only when reason 1
/// applies — otherwise the player fetches segments directly rather than through
/// a local socket.
final class StreamProxy {
    static let shared = StreamProxy()

    private let server = HttpServer()
    private var started = false
    private var port: UInt16 = 0
    /// session → header set captured at detection time.
    private var sessions: [String: [String: String]] = [:]
    /// id → upstream URL. The URL is kept HERE rather than encoded into the
    /// proxy URL: base64 of a real segment URL routinely contains `/` and `=`,
    /// and query-string parsing mangles both (`+` also decodes to a space), so
    /// every segment request failed while the shorter playlist URL happened to
    /// survive. An opaque id in the path has nothing to misparse.
    private var targets: [String: (url: URL, session: String)] = [:]
    /// "session|url" → id, so a URL repeated in a playlist reuses its id.
    private var targetIDs: [String: String] = [:]
    private var currentSession: String?
    private var counter = 0
    private let lock = NSLock()

    private init() { route() }

    // MARK: public

    /// Returns a localhost URL that proxies `url` using `headers`.
    /// Falls back to the original URL if the server can't start.
    ///
    /// `playlistHint` appends `.m3u8` to the proxy URL. libVLC decides its
    /// demuxer from the extension as well as the MIME type, and these CDNs give
    /// it neither — so the hint plus the relay's corrected Content-Type make
    /// both agree that this is HLS.
    func proxied(url: URL, headers: [String: String], playlistHint: Bool = false) -> URL {
        guard start() else { return url }
        let session = UUID().uuidString
        lock.lock()
        // Starting a new item retires the previous one's registry — a long VOD
        // playlist can register thousands of segments.
        if let old = currentSession {
            sessions[old] = nil
            targets = targets.filter { $0.value.session != old }
            targetIDs = targetIDs.filter { !$0.key.hasPrefix("\(old)|") }
        }
        currentSession = session
        sessions[session] = headers
        lock.unlock()
        return proxyURL(for: url, session: session, suffix: playlistHint ? ".m3u8" : "") ?? url
    }

    // MARK: server

    @discardableResult
    private func start() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if started { return true }
        do {
            try server.start(0, forceIPv4: true)   // 0 = OS picks a free port
            port = UInt16(try server.port())
            started = true
            return true
        } catch {
            return false
        }
    }

    /// Register `target` and return its localhost URL. Both path components are
    /// a UUID and a base-36 counter, so nothing needs escaping.
    private func proxyURL(for target: URL, session: String, suffix: String = "") -> URL? {
        let key = "\(session)|\(target.absoluteString)"
        lock.lock()
        let id: String
        if let existing = targetIDs[key] {
            id = existing
        } else {
            counter += 1
            id = String(counter, radix: 36)
            targets[id] = (target, session)
            targetIDs[key] = id
        }
        lock.unlock()
        return URL(string: "http://127.0.0.1:\(port)/p/\(session)/\(id)\(suffix)")
    }

    private func route() {
        server["/p/:session/:id"] = { [weak self] request in
            guard let self,
                  let session = request.params[":session"],
                  let id = request.params[":id"]
            else { return .badRequest(nil) }

            // The id may carry the .m3u8 demuxer hint; it is not part of the key.
            let key = id.hasSuffix(".m3u8") ? String(id.dropLast(5)) : id
            self.lock.lock()
            let headers = self.sessions[session] ?? [:]
            let target = self.targets[key]?.url
            self.lock.unlock()

            guard let target else { return .badRequest(nil) }

            // Pass the client's Range through so seeking works on progressive files.
            let range = request.headers["range"]
            let upstream = UpstreamStream(url: target, headers: headers, range: range)
            guard upstream.waitForResponse() else {
                upstream.cancel()
                return .internalServerError
            }

            // Enough to recognise a playlist, and to see a decoy image header.
            let prefix = upstream.read(atLeast: 64 * 1024)

            if self.isPlaylist(target: target, mime: upstream.mime, body: prefix) {
                let body = prefix + upstream.readToEnd()
                upstream.cancel()
                let rewritten = self.rewritePlaylist(body, base: target, session: session)
                return .ok(.data(rewritten, contentType: "application/vnd.apple.mpegurl"))
            }

            // Only safe on a whole-body response: stripping bytes would
            // invalidate the offsets a ranged request was answered with.
            let head = range == nil ? Self.stripDecoyHeader(prefix) : prefix

            var out = ["Content-Type": upstream.mime ?? "application/octet-stream"]
            out["Accept-Ranges"] = "bytes"
            upstream.contentRange.map { out["Content-Range"] = $0 }
            // A stripped decoy makes the body shorter than upstream said.
            if let length = upstream.contentLength {
                out["Content-Length"] = String(max(0, length - (prefix.count - head.count)))
            }
            return .raw(upstream.status, upstream.status == 206 ? "Partial Content" : "OK", out) { writer in
                // The player closing the connection throws here, which is how a
                // seek or a stop ends the transfer rather than downloading on.
                defer { upstream.cancel() }
                try writer.write(head)
                while let chunk = upstream.next() {
                    try writer.write(chunk)
                }
            }
        }
        // A saved download's folder, served as the HTTP stream it was before it
        // was saved. The Apple player does not open a playlist from disk the way
        // it opens one from a server — it sits on the spinner without an error —
        // and the segments keep any decoy image header the CDN glued on, which
        // only this relay strips.
        server["/d/:id/:file"] = { request in
            guard let id = request.params[":id"], UUID(uuidString: id) != nil,
                  let file = request.params[":file"], !file.contains("..")
            else { return .badRequest(nil) }
            let url = DownloadStore.root.appendingPathComponent(id).appendingPathComponent(file)
            let ext = url.pathExtension.lowercased()
            let type: String
            switch ext {
            case "m3u8": type = "application/vnd.apple.mpegurl"
            case "ts": type = "video/MP2T"
            case "mp4", "m4s", "m4v": type = "video/mp4"
            case "vtt": type = "text/vtt"
            default: type = Self.sniffedType(url) ?? "application/octet-stream"
            }

            // A whole saved film, not a segment. Served from the file in pieces:
            // stripping and slicing it as one `Data` copied the requested range
            // into memory, and a player's "bytes=0-" asks for all of it — a
            // multi-gigabyte MKV killed the app.
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?
                .int64Value ?? 0
            if size > Self.wholeFileLimit {
                return Self.ranged(url, size: size, type: type, range: request.headers["range"])
            }

            guard let raw = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .notFound }
            if ext == "m3u8" { return .ok(.data(raw, contentType: type)) }

            // Whole file stripped first, then ranged: offsets are the player's
            // view of the body, which is the stripped one.
            let body = Self.stripDecoyHeader(raw)
            var out = ["Content-Type": type, "Accept-Ranges": "bytes"]
            var slice = body
            var status = 200
            if let spec = request.headers["range"], spec.hasPrefix("bytes="),
               !body.isEmpty {
                let parts = spec.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
                let start = Int(parts.first ?? "") ?? 0
                let end = parts.count > 1 ? Int(parts[1]) ?? body.count - 1 : body.count - 1
                let lower = min(max(0, start), body.count - 1)
                let upper = min(max(lower, end), body.count - 1)
                slice = body.subdata(in: (body.startIndex + lower)..<(body.startIndex + upper + 1))
                out["Content-Range"] = "bytes \(lower)-\(upper)/\(body.count)"
                status = 206
            }
            out["Content-Length"] = String(slice.count)
            return .raw(status, status == 206 ? "Partial Content" : "OK", out) { writer in
                try writer.write(slice)
            }
        }
    }

    /// Above this a saved file is a whole video, not a segment, and is served
    /// from disk in pieces with no decoy check: decoys are a per-segment trick.
    private static let wholeFileLimit: Int64 = 32 << 20

    /// A byte range of a large file, read and written a megabyte at a time so
    /// memory stays flat whatever the player asks for.
    private static func ranged(_ url: URL, size: Int64, type: String, range: String?) -> HttpResponse {
        var lower: Int64 = 0
        var upper = size - 1
        var status = 200
        if let range, range.hasPrefix("bytes=") {
            let parts = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            if let first = parts.first, let start = Int64(first) {
                lower = min(max(0, start), size - 1)
                if parts.count > 1, let end = Int64(parts[1]) { upper = min(max(lower, end), size - 1) }
            } else if parts.count > 1, let suffix = Int64(parts[1]) {
                // "bytes=-N": the last N bytes.
                lower = max(0, size - suffix)
            }
            status = 206
        }
        var headers = [
            "Content-Type": type, "Accept-Ranges": "bytes",
            "Content-Length": String(upper - lower + 1),
        ]
        if status == 206 { headers["Content-Range"] = "bytes \(lower)-\(upper)/\(size)" }
        return .raw(status, status == 206 ? "Partial Content" : "OK", headers) { writer in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(lower))
            var left = upper - lower + 1
            while left > 0 {
                let chunk = try handle.read(upToCount: Int(min(left, 1 << 20))) ?? Data()
                if chunk.isEmpty { break }
                try writer.write(chunk)
                left -= Int64(chunk.count)
            }
        }
    }

    /// The type of an extensionless saved file from its first bytes. A plain
    /// download is stored as `video`, and an octet-stream told the Apple player
    /// nothing about what it was opening.
    static func sniffedType(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count >= 8 else { return nil }
        let bytes = [UInt8](head)
        if bytes.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) {
            // Matroska and WebM share the EBML header.
            return "video/x-matroska"
        }
        if bytes[4...7].elementsEqual(Array("ftyp".utf8)) { return "video/mp4" }
        if bytes[0] == 0x47 { return "video/MP2T" }
        return nil
    }

    /// The HTTP URL for a file inside a saved download, or the file's own URL
    /// when it is not one or the server cannot start.
    func localURL(for file: URL) -> URL {
        let root = DownloadStore.root.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        guard file.isFileURL, path.hasPrefix(root + "/"), start() else { return file }
        let parts = path.dropFirst(root.count + 1).split(separator: "/")
        guard parts.count == 2 else { return file }
        return URL(string: "http://127.0.0.1:\(self.port)/d/\(parts[0])/\(parts[1])") ?? file
    }

    // MARK: decoy headers

    /// Some CDNs glue a small valid image (commonly a 69-byte PNG) to the front
    /// of every MPEG-TS segment to disguise it. FFmpeg-based players survive
    /// this because their TS demuxer hunts for the 0x47 sync byte; libVLC probes
    /// the first bytes, sees an image, and refuses the stream — so it never
    /// plays at all. Strip the decoy so what we serve starts at a packet.
    ///
    /// Content-driven, not per-site: it only fires when the body opens with an
    /// image magic AND a real 188-byte TS lock is found behind it, so genuine
    /// media (and genuine images) pass through untouched.
    static func stripDecoyHeader(_ body: Data) -> Data {
        let imageMagics: [[UInt8]] = [
            [0x89, 0x50, 0x4E, 0x47],   // PNG
            [0xFF, 0xD8, 0xFF],         // JPEG
            [0x47, 0x49, 0x46, 0x38],   // GIF
            [0x52, 0x49, 0x46, 0x46],   // RIFF/WEBP
        ]
        let bytes = [UInt8](body.prefix(8192))
        guard bytes.count > 8,
              imageMagics.contains(where: { bytes.starts(with: $0) })
        else { return body }

        let total = body.count
        for offset in 0..<bytes.count where bytes[offset] == 0x47 {
            let available = min(20, (total - offset) / 188)
            guard available >= 2 else { break }
            var locked = 0
            var i = offset
            while locked < available, i < total, body[body.startIndex + i] == 0x47 {
                locked += 1
                i += 188
            }
            if locked == available {
                return body.subdata(in: (body.startIndex + offset)..<body.endIndex)
            }
        }
        return body
    }

    // MARK: HLS rewriting

    private func isPlaylist(target: URL, mime: String?, body: Data) -> Bool {
        if let mime, mime.lowercased().contains("mpegurl") { return true }
        let path = target.path.lowercased()
        if path.hasSuffix(".m3u8") { return true }
        // Some CDNs serve playlists as .txt — sniff the magic line.
        return body.prefix(7) == Data("#EXTM3U".utf8)
    }

    /// Point every URI in the playlist back at this proxy, resolved absolutely.
    private func rewritePlaylist(_ data: Data, base: URL, session: String) -> Data {
        guard let text = String(data: data, encoding: .utf8) else { return data }

        let lines = text.components(separatedBy: .newlines).map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return line }

            if trimmed.hasPrefix("#") {
                // Rewrite URI="…" (EXT-X-KEY, EXT-X-MEDIA audio/subtitle renditions).
                return rewriteURIAttribute(in: line, base: base, session: session)
            }
            // A bare line is a segment or variant playlist.
            guard let abs = URL(string: trimmed, relativeTo: base)?.absoluteURL,
                  let proxied = proxyURL(for: abs, session: session) else { return line }
            return proxied.absoluteString
        }
        return Data(lines.joined(separator: "\n").utf8)
    }

    private func rewriteURIAttribute(in line: String, base: URL, session: String) -> String {
        guard let start = line.range(of: "URI=\"") else { return line }
        let after = line[start.upperBound...]
        guard let end = after.range(of: "\"") else { return line }
        let uri = String(after[..<end.lowerBound])
        guard let abs = URL(string: uri, relativeTo: base)?.absoluteURL,
              let proxied = proxyURL(for: abs, session: session) else { return line }
        return line.replacingOccurrences(of: "URI=\"\(uri)\"", with: "URI=\"\(proxied.absoluteString)\"")
    }
}

/// One upstream response, pulled chunk by chunk.
///
/// Swifter serves each request on its own thread and writes the body from a
/// closure, so the relay needs to *pull* bytes; URLSession pushes them. This
/// bridges the two with a bounded buffer: the delegate blocks once `highWater`
/// bytes are waiting, which is what stops a fast CDN filling memory with a film
/// the player has not reached yet.
final class UpstreamStream: NSObject, URLSessionDataDelegate {
    private static let highWater = 4 << 20

    private let condition = NSCondition()
    private var buffer = Data()
    private var finished = false
    private var failed = false
    private var responded = false
    private var cancelled = false

    private(set) var status = 200
    private(set) var mime: String?
    private(set) var contentRange: String?
    private(set) var contentLength: Int?

    private var session: URLSession!
    private var task: URLSessionDataTask?

    init(url: URL, headers: [String: String], range: String?) {
        super.init()
        var request = URLRequest(url: url)
        // No overall timeout: this is a whole film, not a request. The wait for
        // the first response is bounded in `waitForResponse` instead.
        request.timeoutInterval = 30
        // Replay every captured header verbatim (Referer, Origin, UA, Cookie…).
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1   // ours to block for backpressure
        session = URLSession(configuration: .default, delegate: self, delegateQueue: queue)
        task = session.dataTask(with: request)
        task?.resume()
    }

    /// Blocks until the upstream headers arrive. False when it failed or refused.
    func waitForResponse(timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        while !responded, !finished, !failed {
            if !condition.wait(until: deadline) { break }
        }
        let ok = responded && (200..<300).contains(status)
        condition.unlock()
        return ok
    }

    /// What to say when `waitForResponse` came back false: the site's answer, or
    /// 503 when there was none.
    var refusedStatus: Int {
        condition.lock()
        defer { condition.unlock() }
        return responded ? status : 503
    }

    /// The next bytes to write, or nil at the end of the body.
    func next() -> Data? {
        condition.lock()
        defer { condition.unlock() }
        while buffer.isEmpty, !finished, !failed, !cancelled {
            condition.wait()
        }
        guard !buffer.isEmpty else { return nil }
        let chunk = buffer
        buffer.removeAll(keepingCapacity: true)
        condition.broadcast()   // room again: let the delegate carry on
        return chunk
    }

    /// At least `count` bytes, or fewer if the body ends first.
    func read(atLeast count: Int) -> Data {
        var data = Data()
        while data.count < count, let chunk = next() {
            data.append(chunk)
        }
        return data
    }

    /// The rest of the body. Only for playlists, which are small by nature.
    func readToEnd() -> Data {
        var data = Data()
        while let chunk = next() {
            data.append(chunk)
            if data.count > 8 << 20 { break }   // a playlist is never this big
        }
        return data
    }

    func cancel() {
        condition.lock()
        cancelled = true
        finished = true
        buffer.removeAll()
        condition.broadcast()
        condition.unlock()
        task?.cancel()
        session?.invalidateAndCancel()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        condition.lock()
        status = http?.statusCode ?? 200
        mime = http?.value(forHTTPHeaderField: "Content-Type") ?? response.mimeType
        contentRange = http?.value(forHTTPHeaderField: "Content-Range")
        let declared = response.expectedContentLength
        contentLength = declared > 0 ? Int(declared) : nil
        responded = true
        condition.broadcast()
        condition.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        condition.lock()
        buffer.append(data)
        condition.broadcast()
        // Backpressure: hold the delegate queue until the writer has caught up.
        while buffer.count >= Self.highWater, !cancelled {
            condition.wait()
        }
        condition.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        condition.lock()
        finished = true
        if error != nil, !cancelled { failed = true }
        condition.broadcast()
        condition.unlock()
        session.finishTasksAndInvalidate()
    }
}
