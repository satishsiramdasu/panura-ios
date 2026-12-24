import Foundation

/// A playable media item — local file, remote stream, or an extracted video.
struct MediaItem: Identifiable, Hashable {
    let id: String
    var title: String
    var url: URL
    var isLocal: Bool
    var durationSeconds: Double?
    var thumbnailURL: URL?
    /// Tried when `thumbnailURL` will not load (see `PosterThumb.alternate`).
    var thumbnailAlternateURL: URL?
    /// Headers for local playback. Narrowed by the site rule, because requiring
    /// `Origin` forces the stream through the local relay and libVLC sends the
    /// rest natively.
    var headers: [String: String] = [:]
    /// What a *second device* should send: Referer and User-Agent, never Origin
    /// or Cookie.
    ///
    /// Casting must use this, not `headers`. A session cookie is bound to the IP
    /// and User-Agent that obtained it, so replaying it from a TV is worse than
    /// sending none — the origin sees a cookie it knows is wrong. Proven by
    /// casting one video from both phones to the same TV: Android's
    /// [User-Agent, Referer, …] played; iOS's [Origin, Cookie, Referer,
    /// User-Agent] got HTTP 200 with a body reading "security error".
    var castHeaders: [String: String] = [:]
    /// Sidecar subtitles sniffed from the page, sideloaded into the player.
    var subtitles: [SubtitleTrack] = []
    /// A thumbnail VTT the page offered for scrubbing previews. See
    /// `ThumbnailTrack`.
    var previewTrack: URL?
    /// `hls` | `mp4` | `dash` hint from the manifest rule; drives the cast MIME
    /// type, which cannot be guessed from an extensionless URL.
    var contentType: String?
    /// Which part of the app started this.
    ///
    /// Only the browser's player carries an interstitial, so the player has to
    /// be able to tell a page's video from a channel, a NAS file or something
    /// in the camera roll. `isLocal` cannot answer it — an IPTV channel and a
    /// browser stream are both remote.
    var origin: Origin = .other
    /// Played out of a private browser. Belongs to the playback, not to the
    /// browser's mode at the moment of asking: a file from Videos or Continue
    /// Watching while the browser happens to be private is not private, and
    /// flipping the switch mid-film does not change what this one was
    /// (Android daf605b). Keeps it out of Continue Watching and resume.
    var isPrivate = false
    /// Which video of the Photos library this is. `url` cannot say: Photos lets
    /// the app read that file only until it is closed, so playing it another day
    /// means asking for it by this.
    var photoID: String?

    /// A video of the Photos library, with the file Photos gave for it.
    static func library(_ id: String, title: String, url: URL) -> MediaItem {
        var item = MediaItem(title: title, url: url, isLocal: true)
        item.photoID = id
        return item
    }

    enum Origin: String, Hashable {
        /// Found on a web page by the browser. The one that monetises.
        case browser
        /// Everything else: the library, a server, a playlist, a pasted
        /// address. Ad-free, and AirPlay is ad-free for the same reason —
        /// we monetise what we built, and the system's route picker is not
        /// ours.
        case other
    }

    init(
        id: String = UUID().uuidString,
        title: String,
        url: URL,
        isLocal: Bool = false,
        durationSeconds: Double? = nil,
        thumbnailURL: URL? = nil,
        headers: [String: String] = [:],
        castHeaders: [String: String] = [:],
        subtitles: [SubtitleTrack] = [],
        contentType: String? = nil,
        origin: Origin = .other
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.isLocal = isLocal
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.headers = headers
        // Falling back keeps every caller that has only one set working.
        self.castHeaders = castHeaders.isEmpty ? headers : castHeaders
        self.subtitles = subtitles
        self.contentType = contentType
        self.origin = origin
    }
}

/// How a stream came to our attention — the badge beside every detection.
///
/// Diagnostic, not decoration: when a site misbehaves, "did a rule claim this
/// or did we guess it off the page text" is the first question asked, and this
/// answers it without opening Diagnostics. Same three buckets as Android's
/// `DetectionSource`, so a screenshot from either app reads the same.
enum DetectionSource: String, Hashable {
    /// Scanned out of markup or an inline script body.
    case text
    /// Seen on the wire — an XHR/fetch hook, or a navigation the app caught.
    case network
    /// Claimed by a manifest site rule, or proven by an `#EXTM3U` body.
    case rule
    /// Nothing said. Renders no badge rather than a shrug.
    case unknown

    init(raw: String?) {
        self = DetectionSource(rawValue: (raw ?? "").lowercased()) ?? .unknown
    }

    /// Android's mapping: code, swap-vertical, bolt.
    var icon: String {
        switch self {
        case .text: return "chevron.left.forwardslash.chevron.right"
        case .network: return "arrow.up.arrow.down"
        case .rule: return "bolt.fill"
        case .unknown: return "questionmark"
        }
    }

    var label: String {
        switch self {
        case .text: return "Found in page text"
        case .network: return "Found in network traffic"
        case .rule: return "Matched a site rule"
        case .unknown: return ""
        }
    }
}

/// A found video reported by the browser extractor (parallels
/// `PanuraExtractor.onVideoFound(url, title)` on Android).
struct ExtractedVideo: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let title: String
    /// A title that beats the page's, set when the page title describes the
    /// wrong thing: a tapped link to a file on a directory listing would
    /// otherwise play, cast and save as "Index of /downloads/".
    var fixedTitle: String?
    /// Rule-narrowed, for local playback.
    let headers: [String: String]
    /// Untrimmed, for casting — see `MediaItem.castHeaders`.
    var castHeaders: [String: String] = [:]
    /// `hls` | `mp4` | `dash` from the manifest rule, when one matched.
    /// Extensionless manifests can't be identified from the URL alone.
    var contentType: String?
    /// True when a manifest site rule claimed this URL. The probe must not read
    /// such a stream: those hosts hand out single-use tokens, and a probe that
    /// spends one leaves the player with a 410.
    var ruleMatched: Bool = false
    /// Which hook found this. Drives the badge on the bar and in the sheet.
    var source: DetectionSource = .unknown
    /// Liveness, from `StreamProbe`. `.skipped` for anything that isn't direct
    /// media — an embed page has nothing to probe.
    var probeState: StreamProbe.State = .skipped
    /// Resolution / size / HLS kind, once the probe has answered.
    var probeResult: StreamProbe.Result?

    /// Filename for the found-bar. The last path segment, except when that is a
    /// generic playlist name (`master.m3u8` and friends), where the descriptive
    /// parent segment says far more —
    /// `…/1080P_4000K_54254475.mp4/master.m3u8` → `1080P_4000K_54254475.mp4`.
    var fileLabel: String {
        let segments = url.path.split(separator: "/").filter { !$0.isEmpty }
        guard let last = segments.last else { return url.host ?? "Stream" }
        let generic: Set<String> = [
            "master.m3u8", "index.m3u8", "playlist.m3u8", "video.m3u8", "media.m3u8",
            "master.txt", "index.txt", "manifest.mpd", "stream.m3u8",
        ]
        if generic.contains(last.lowercased()), segments.count >= 2 {
            return String(segments[segments.count - 2])
        }
        return String(last)
    }
}

extension Array where Element == ExtractedVideo {
    /// List order: reachable streams first, adverts and previews after the real
    /// thing (see `extras`), best resolution first inside that, dead ones last.
    /// Stable, so equal-ranked rows keep detection order.
    ///
    /// `.skipped` is an embed page rather than a probed stream — no resolution
    /// to compare, but nothing says it is dead either, so it sits below
    /// confirmed streams and above the ones that failed.
    func byQuality() -> [ExtractedVideo] {
        func rank(_ v: ExtractedVideo) -> Int {
            switch v.probeState {
            case .active: return 0
            case .pending: return 1
            case .skipped: return 2
            case .inactive: return 3
            }
        }
        let extras = self.extras()
        return enumerated().sorted { a, b in
            let (ra, rb) = (rank(a.element), rank(b.element))
            if ra != rb { return ra < rb }
            let (xa, xb) = (extras.contains(a.element.id), extras.contains(b.element.id))
            if xa != xb { return xb }
            let (pa, pb) = (a.element.probeResult?.pixels ?? 0, b.element.probeResult?.pixels ?? 0)
            if pa != pb { return pa > pb }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// A sidecar subtitle track sniffed from the page (`onSubtitleFound`).
struct SubtitleTrack: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    let label: String
    let language: String
    /// A bitmap subtitle (PGS `.sup`, VobSub `.idx`) rather than text. Only VLC
    /// draws these: the Apple player's overlay and every cast receiver read
    /// text cues, so they skip image tracks.
    var isImage: Bool = false
    /// The format an image track arrived as (`pgs`, `vobsub`), when known.
    var codec: String? = nil

    /// Best available display name.
    var displayName: String {
        if !label.isEmpty { return label }
        if !language.isEmpty { return language.uppercased() }
        return url.lastPathComponent
    }
}
