import SwiftUI
import WebKit

@MainActor
final class BrowserModel: ObservableObject {
    @Published var isLoading = false
    @Published var progress: Double = 0
    /// Mirrored onto the session on every change, because the things that
    /// need to know the page - Home's private toggle, and a rebuilt web view
    /// looking for what to load - both outlive this model.
    @Published var currentURL: URL? {
        didSet { BrowserSession.shared.pageChanged(to: currentURL) }
    }
    @Published var pageTitle = ""
    /// Something has been drawn. Until then a web view is a white sheet.
    @Published var isDrawn = false
    /// The current page's own icon, reported by `FaviconScript`.
    ///
    /// Cleared the moment a navigation starts, so the pill never shows the
    /// previous site's mark against this site's address - which is the one
    /// thing a favicon must never do.
    @Published var faviconURL: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    /// Whether the web view asks for desktop pages at the moment.
    private(set) var desktopMode = false
    @Published var foundVideos: [ExtractedVideo] = []
    /// Counts `clearFindings`, so a list emptied by navigation can be told from one
    /// whose last candidate was retracted or probed dead.
    @Published private(set) var navigations = 0
    /// Sidecar subtitles sniffed from the page; attached to whatever the user plays.
    @Published var foundSubtitles: [SubtitleTrack] = []
    /// The page's thumbnail VTT, if it offered one. Reported through the same
    /// door as subtitles, because to a page both are a `<track>`.
    private(set) var previewTrack: URL?
    /// Title/artwork the site published via MediaSession, when available.
    @Published var mediaSessionTitle = ""

    private weak var webView: WKWebView?
    private var seen = Set<String>()
    private var seenSubs = Set<String>()

    /// Desktop UA so sites serve the full site (parity with Android's toggle).
    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 " +
        "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Silences the page while the player is up, and lets it play again after.
    /// Autoplay is on, and the play-click script may just have started the
    /// page's own video; left running under the player, its audio takes the
    /// session and AVPlayer opens paused.
    @MainActor
    func suspendPageMedia(_ suspended: Bool) {
        guard let webView else { return }
        if suspended { webView.pauseAllMediaPlayback(completionHandler: nil) }
        webView.setAllMediaPlaybackSuspended(suspended, completionHandler: nil)
    }

    /// Stops whatever the page is playing, without blocking it from playing again.
    func pauseMedia() {
        webView?.pauseAllMediaPlayback(completionHandler: nil)
    }

    func attach(_ webView: WKWebView) {
        self.webView = webView
        blocking = false
        rules = []
        desktopMode = false
    }

    // MARK: navigation

    func load(_ text: String) {
        let url = Self.normalize(text)
        // Not there yet: it opens on this page once it is.
        guard webView != nil else {
            currentURL = url
            return
        }
        clearFindings()
        switches = []
        prepare(for: url)
        // `#referer=` names the Referer this URL must be fetched with; strip it
        // and send the header. WebKit applies it to this request only — a later
        // in-page navigation carries the page's own referer, same as Android.
        webView?.load(RefererFragment.request(for: url))
    }

    /// Drops the web view's own caches and reloads. Cookies and local storage
    /// are deliberately untouched: one profile serves every site here, so
    /// clearing those would sign the user out everywhere to fix one page.
    func clearCache() {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
        ]
        WKWebsiteDataStore.default().removeData(
            ofTypes: types, modifiedSince: .distantPast
        ) { [weak self] in
            Task { @MainActor in self?.webView?.reload() }
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        clearFindings()
        switches = []
        if let url = webView?.url, prepare(for: url), let bare = Self.withoutKind(url) {
            webView?.load(URLRequest(url: bare))
        } else {
            webView?.reload()
        }
    }

    /// YouTube sends a desktop browser to `?app=desktop`, and that address is the
    /// desktop page for any browser. Nil when there is nothing to take out of it.
    static func withoutKind(_ url: URL) -> URL? {
        guard SiteSettings.key(for: url) == "youtube.com",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.percentEncodedQueryItems else { return nil }
        let kept = items.filter { $0.name != "app" }
        guard kept.count != items.count else { return nil }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return parts.url
    }
    func stop() { webView?.stopLoading() }

    /// Private browsing lives on `BrowserSession`, not here: Home's address
    /// pill toggles it too, and that view owns no web view. This is the
    /// browser's own read of it.
    var privateMode: Bool { BrowserSession.shared.privateMode }

    /// The caller rebuilds the web view (a data store cannot be swapped on a
    /// live one); this only has to say what the mode is and drop the findings
    /// that belonged to the session being thrown away.
    func setPrivateMode(_ on: Bool, keepingPage: Bool = false) {
        guard BrowserSession.shared.privateMode != on else { return }
        BrowserSession.shared.setPrivateMode(on, keepingPage: keepingPage)
        // The findings go whatever happens: they were sniffed by a web view
        // that is about to be thrown away, and a kept page re-sniffs itself
        // when it reloads.
        clearFindings()
    }

    /// `BrowserSession` closed the page. Nothing here may still describe it.
    func pageClosed() {
        clearFindings()
        currentURL = nil
        pageTitle = ""
        isDrawn = false
        isLoading = false
        progress = 0
        canGoBack = false
        canGoForward = false
    }

    // MARK: what each site is set to

    /// Whether the web view hides distractions at the moment.
    private(set) var blocking = false
    /// The blocker's lists, kept so that each site can have them or not.
    var rules: [WKContentRuleList] = []
    private var fetching: Task<Void, Never>?
    /// When the web view changed between phone and desktop pages, since the user
    /// last asked for a page.
    var switches: [Date] = []

    /// Sets the web view up for the site it is about to open. Before the page
    /// loads, so that nothing has to load twice.
    ///
    /// The lists, the script and the user agent stay on a web view until they are
    /// taken off it, whatever it opens next: without this, what one site was set
    /// to was what every site after it got.
    ///
    /// True when it now asks for the other kind of page, phone or desktop.
    @discardableResult
    func prepare(for url: URL) -> Bool {
        guard let host = SiteSettings.key(for: url) else { return false }
        let sites = SiteSettings.shared
        setBlocking(sites.value(.adBlock, host: host))
        let desktop = sites.value(.desktop, host: host)
        guard desktop != desktopMode, let webView else { return false }
        // Two addresses that send each other on, one with a setting of its own and
        // one without, would do so for ever. The one without gives way.
        switches.removeAll { $0.timeIntervalSinceNow < -60 }
        if switches.count >= 4, !sites.hasOwn(.desktop, host: host) { return false }
        switches.append(Date())
        desktopMode = desktop
        webView.customUserAgent = desktop ? Self.desktopUA : nil
        return true
    }

    /// A page kept for going back to was told of the change as it was left, and is
    /// not told of the one back. The same value again would not reach it either.
    func repeatUserAgent() {
        webView?.customUserAgent = desktopMode ? nil : Self.desktopUA
        webView?.customUserAgent = desktopMode ? Self.desktopUA : nil
    }

    private func setBlocking(_ on: Bool) {
        guard on != blocking, let controller = webView?.configuration.userContentController else { return }
        blocking = on
        guard on else {
            controller.removeAllContentRuleLists()
            YouTubeAdScript.remove(from: controller)
            return
        }
        YouTubeAdScript.add(to: controller)
        for list in rules { controller.add(list) }
        if rules.isEmpty { fetchRules() }
    }

    /// Only once a site wants them: off means no lists compiled at all.
    private func fetchRules() {
        guard fetching == nil else { return }
        fetching = Task { @MainActor [weak self] in
            let lists = await FilterListUpdater.current()
            guard let self else { return }
            fetching = nil
            rules = lists
            guard blocking, !lists.isEmpty, let webView else { return }
            for list in lists { webView.configuration.userContentController.add(list) }
            // The page that is open loaded without them.
            webView.reload()
        }
    }

    /// The page's own artwork, from its meta tags — see `PagePosterScript`.
    @Published var pagePoster: URL?
    /// Artwork the site set on the MediaSession, which describes the item
    /// playing rather than the page around it.
    @Published var sessionArtwork: URL?

    /// The picture to show beside a stream found here. The item beats the page:
    /// a series page's og:image is the series, while MediaSession artwork is the
    /// episode.
    var posterURL: URL? { sessionArtwork ?? pagePoster }

    /// What to show if `posterURL` will not load.
    ///
    /// Only ever the page's own artwork, and only when something else outranked
    /// it: if the page poster is already the answer there is nothing to fall
    /// back to.
    var posterFallbackURL: URL? { sessionArtwork == nil ? nil : pagePoster }

    /// Findings belong to a page — drop them whenever we navigate.
    func clearFindings() {
        navigations += 1
        foundVideos.removeAll()
        lookedAt.removeAll()
        foundSubtitles.removeAll()
        previewTrack = nil
        mediaSessionTitle = ""
        pagePoster = nil
        sessionArtwork = nil
        seen.removeAll()
        seenSubs.removeAll()
    }



    // MARK: detection

    /// Best playable stream first — see `byQuality()`. Everything that shows a
    /// list of detections reads this, and the found-bar speaks for its first
    /// entry, so the stream named on the bar is the one Play would have picked.
    var orderedVideos: [ExtractedVideo] { foundVideos.byQuality() }

    func report(
        url: URL,
        title: String,
        headers: [String: String],
        castHeaders: [String: String] = [:],
        contentType: String? = nil,
        ruleMatched: Bool = false,
        source: DetectionSource = .unknown
    ) {
        // Detection turned off for this site: the scripts still run — they are
        // registered when the web view is built — but nothing they find is
        // kept, which is what the switch promises.
        guard SiteSettings.shared.value(.detection, host: SiteSettings.key(for: currentURL))
        else { return }
        let key = url.absoluteString
        guard !seen.contains(key) else { return }
        seen.insert(key)
        let name = title.isEmpty ? mediaSessionTitle : title
        // An embed page has nothing to probe; direct media is probed at once,
        // because the bar wants its quality and size the moment it appears.
        let direct = StreamProbe.isDirectMedia(url) || contentType != nil
        let video = ExtractedVideo(
            url: url, title: name, headers: headers,
            castHeaders: castHeaders.isEmpty ? headers : castHeaders,
            contentType: contentType,
            ruleMatched: ruleMatched,
            source: source,
            probeState: direct ? .pending : .skipped
        )
        foundVideos.append(video)
        if direct { startProbe(video) }
        if Self.looksPlaylist(url, contentType: contentType) {
            scanImageSubtitles(url, headers: headers)
        }
    }

    private static func looksPlaylist(_ url: URL, contentType: String?) -> Bool {
        if let type = contentType?.lowercased(), type.contains("mpegurl") { return true }
        let path = url.path.lowercased()
        return path.hasSuffix(".m3u8") || path.hasSuffix(".m3u")
    }

    /// Image subtitles the master names as `#OTT-SUB-IMG` comments. The page's
    /// hooks cannot see them: the players fetch the master body natively.
    private func scanImageSubtitles(_ url: URL, headers: [String: String]) {
        let page = currentURL
        Task { [weak self] in
            let tracks = await ImageSubtitles.fetch(url, headers: headers)
            guard let self, self.currentURL == page else { return }
            for track in tracks {
                let key = track.url.absoluteString
                guard !self.seenSubs.contains(key) else { continue }
                self.seenSubs.insert(key)
                self.foundSubtitles.append(track)
            }
        }
    }

    // MARK: a tapped link to a video file

    /// What the "Video link" dialog is showing.
    struct DirectLinkOffer: Identifiable {
        enum State {
            /// The precheck is still out. Play, Cast and Save already work.
            case checking
            case ready(DirectLinkProbe.Details)
            /// 404/410.
            case gone
        }

        let id = UUID()
        let video: ExtractedVideo
        var state: State = .checking
    }

    /// The link somebody tapped, while the dialog about it is up.
    @Published var directLink: DirectLinkOffer?

    /// A tap on a link to a video file. The dialog opens at once, saying it is
    /// checking, and fills in what the file turns out to be.
    ///
    /// Not added to the found list: the dialog is the answer to this tap, and a
    /// bar and a sheet appearing under it said the same thing twice. If the
    /// link proves to be a web page after all, `openAsPage` carries on the
    /// navigation that was cancelled to ask.
    func offerDirectLink(_ video: ExtractedVideo, openAsPage: @escaping () -> Void) {
        // The dialog names the file, so Play, Cast and Save do too.
        var video = video
        video.fixedTitle = video.fileLabel.removingPercentEncoding ?? video.fileLabel
        let offer = DirectLinkOffer(video: video)
        directLink = offer
        Task { [weak self] in
            let verdict = await DirectLinkProbe.check(url: video.url, headers: video.headers)
            guard let self, self.directLink?.id == offer.id else { return }
            switch verdict {
            case .video(let details): self.directLink?.state = .ready(details)
            case .gone: self.directLink?.state = .gone
            case .notVideo:
                self.directLink = nil
                openAsPage()
            }
        }
    }

    /// Probes one detection and folds the answer back into its row.
    ///
    /// An inactive result drops the row outright rather than listing it: only
    /// 404/410 reach that state (see `StreamProbe`), so it is proof the link is
    /// gone — and a re-probe could only ever confirm it again.
    private func startProbe(_ video: ExtractedVideo) {
        let key = video.url.absoluteString
        Task { [weak self] in
            let outcome = await StreamProbe.probe(
                url: video.url, headers: video.headers, ruleMatched: video.ruleMatched
            )
            await MainActor.run {
                guard let self,
                      let i = self.foundVideos.firstIndex(where: { $0.url.absoluteString == key })
                else { return }
                guard outcome.active else {
                    self.foundVideos.remove(at: i)
                    return
                }
                self.foundVideos[i].probeState = .active
                // The file may have been looked over while this was asking.
                let known = self.foundVideos[i].probeResult
                self.foundVideos[i].probeResult = outcome.result?.filled(from: known) ?? known
                self.learnLengths()
            }
        }
    }

    private var lookedAt: Set<ExtractedVideo.ID> = []

    /// What tells a film from an advert, for plain files: a playlist's probe
    /// already knows. Only when there is something to tell apart, and only for
    /// the first few.
    private func learnLengths() {
        guard foundVideos.count > 1 else { return }
        let unknown = foundVideos.filter {
            $0.probeState == .active && $0.probeResult?.seconds == nil && !lookedAt.contains($0.id)
        }
        for video in unknown where lookedAt.count < 6 { lookUp(video) }
    }

    /// Reads a plain file's length, size and picture size into its row. A
    /// rule-matched stream is never read: those hosts hand out single-use
    /// tokens, and a look that spends one leaves the player with a 410. A
    /// playlist has been read already, by the probe that made its row.
    func lookUp(_ video: ExtractedVideo) {
        guard !video.ruleMatched, !video.isHLS, StreamProbe.isDirectMedia(video.url),
              lookedAt.insert(video.id).inserted
        else { return }
        Task { [weak self] in
            guard case .video(let details) = await DirectLinkProbe.check(url: video.url, headers: video.headers),
                  let self, let i = self.foundVideos.firstIndex(where: { $0.id == video.id })
            else { return }
            let looked = StreamProbe.Result(
                resolution: details.resolution, fileSize: details.size,
                duration: details.duration, seconds: details.seconds
            )
            self.foundVideos[i].probeResult = self.foundVideos[i].probeResult?.filled(from: looked) ?? looked
        }
    }

    /// Re-probe everything still listed — the sheet's refresh. Rows go back to
    /// `.pending` so the bar says a check is running rather than showing stale
    /// numbers as if they were fresh.
    func refreshProbes() {
        lookedAt.removeAll()
        for i in foundVideos.indices where foundVideos[i].probeState != .skipped {
            foundVideos[i].probeState = .pending
            foundVideos[i].probeResult = nil
            startProbe(foundVideos[i])
        }
    }

    /// Drop one detection by hand. It stays in `seen`, so the same URL sighted
    /// again cannot resurrect the row the user just dismissed.
    func remove(_ video: ExtractedVideo) {
        foundVideos.removeAll { $0.id == video.id }
    }

    /// Drop a hit later proven to be a segment. It stays in `seen` so the same
    /// URL cannot be re-added by a subsequent sighting.
    func retract(url: URL) {
        foundVideos.removeAll { $0.url == url }
    }

    /// A URL reported at request time, whose body later proved it a manifest.
    /// Without this the type stays empty and the player cannot tell libVLC what
    /// a `.txt` playlist served as text/plain actually is.
    func confirmType(url: URL, type: String) {
        guard let i = foundVideos.firstIndex(where: { $0.url == url }) else { return }
        foundVideos[i].contentType = type
    }

    func reportSubtitle(url: URL, label: String, language: String) {
        let key = url.absoluteString
        guard !seenSubs.contains(key) else { return }
        seenSubs.insert(key)
        // A bitmap sidecar (`.sup`, `.idx`) is binary: the text check below
        // would find no cues and drop it. Listed as an image track instead.
        if let codec = ImageSubtitles.codec(for: url) {
            foundSubtitles.append(SubtitleTrack(
                url: url,
                label: label.isEmpty ? ImageSubtitles.label(language: language, codec: codec) : label,
                language: language,
                isImage: true,
                codec: codec
            ))
            return
        }
        // A `.vtt` can be a strip of scrubbing thumbnails rather than words —
        // JW Player's thumbnails track. Listed as a subtitle it was a track
        // with nothing to say; read once, it goes to the scrub preview instead.
        let page = currentURL
        Task { [weak self] in
            let kind = await ThumbnailTrack.classify(url, page: page)
            guard let self, self.currentURL == page else { return }
            switch kind {
            case .thumbnails:
                self.previewTrack = url
            case .subtitles:
                self.foundSubtitles.append(SubtitleTrack(url: url, label: label, language: language))
            case .empty:
                // Listed by the player, holding no captions.
                break
            }
        }
    }

    /// Build the playable item for a detection, carrying page subtitles with it.
    func playable(_ video: ExtractedVideo) -> MediaItem {
        var item = MediaItem(
            // The title the found sheet shows: the page's current one. `video.title` was
            // captured at detection and is often stale or empty by the time of the tap.
            title: video.fixedTitle ?? (!pageTitle.isEmpty ? pageTitle : (video.title.isEmpty ? (mediaSessionTitle.isEmpty ? "Video" : mediaSessionTitle) : video.title)),
            url: video.url,
            thumbnailURL: posterURL,
            headers: video.headers,
            castHeaders: video.castHeaders,
            subtitles: foundSubtitles,
            contentType: video.contentType,
            // The one origin that carries an ad. Set here rather than at the
            // call site because this is the browser's own factory: anything
            // built by it came off a page.
            origin: .browser
        )
        item.thumbnailAlternateURL = posterFallbackURL
        item.previewTrack = previewTrack
        item.isPrivate = privateMode
        return item
    }

    /// Turn a raw address-bar string into a URL, defaulting to a web search.
    ///
    /// Written out with http:// it is an address whatever follows: a machine at
    /// home may be called `http://nas:8096`, with no dot in it.
    static func normalize(_ text: String) -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isWhole = ["http://", "https://"].contains { trimmed.lowercased().hasPrefix($0) }
        if isWhole || trimmed.contains("."), !trimmed.contains(" "),
           let url = URL(string: isWhole ? trimmed : "https://\(trimmed)"), url.host?.isEmpty == false {
            return url
        }
        return SearchEngine.current.results(for: trimmed)
    }
}
