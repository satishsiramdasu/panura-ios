import CryptoKit
import Foundation

/// Frames captured for the Continue Watching row.
///
/// Caches rather than Documents: these are regenerated the next time an item
/// plays, so they must not count against the user's storage or be backed up.
/// Every read therefore has to tolerate the file having vanished.
enum ResumeThumbnails {
    static var directory: URL {
        let dir = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("resume-thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Hashed rather than derived from the URL: stream URLs carry query strings
    /// and tokens that are neither filename-safe nor length-bounded.
    static func path(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined().prefix(32)
        return directory.appendingPathComponent("\(name).jpg").path
    }

    /// Where a frame kept earlier is now: an update can move the app's folder, and
    /// entries hold the whole path.
    static func current(_ path: String) -> String {
        directory.appendingPathComponent((path as NSString).lastPathComponent).path
    }

    static func remove(_ path: String?) {
        guard let path = path.map(current) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }
}

/// A site the user pinned (bookmark) or visited (history). One shape for both —
/// the two lists differ only in how they are ordered and trimmed.
struct SiteEntry: Codable, Identifiable, Hashable {
    var url: String
    var title: String
    var visits: Int = 1
    var lastVisit: Date = .init()
    /// The page's own artwork, when whoever saved the entry knew it. Optional
    /// rather than defaulted, because the synthesised decoder reads an Optional
    /// with `decodeIfPresent` and so keeps reading entries written before this
    /// property existed; a non-optional with a default would throw on all of
    /// them and empty every list on first launch after the update.
    var poster: String?
    /// The second answer, for a page that gave two and whose first one does not
    /// load. Saved alongside rather than resolved at save time: which of the
    /// two works is something only a fetch can decide, and the entry is written
    /// from a tap that must not wait on the network.
    var posterAlt: String?
    /// A video in this phone's library rather than a page on the web, in which
    /// case `url` is the Photos local identifier. Optional for the same reason
    /// `poster` is: entries written before this existed must still decode.
    var isLocal: Bool?
    /// A film or an episode off a playlist: `url` is the video itself, and stays
    /// good, where one found on a page is dead within hours.
    var isStream: Bool?

    var id: String { url }

    var host: String {
        guard let h = URL(string: url)?.host else { return url }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// What to play, where the entry is a video and not a page to look for one on.
    var stream: MediaItem? {
        guard isStream == true, let address = URL(string: url) else { return nil }
        return MediaItem(title: title, url: address, thumbnailURL: poster.flatMap(URL.init(string:)))
    }

    /// Google's favicon service — same endpoint Android's home grid uses, so the
    /// two platforms show identical icons.
    var faviconURL: URL? {
        URL(string: "https://t3.gstatic.com/faviconV2?client=SOCIAL&type=FAVICON"
            + "&fallback_opts=TYPE,SIZE,URL&url=https://\(host)&size=64")
    }
}

/// Per-host tally behind Most Visited, kept apart from the per-URL history the
/// way browsers do it: history answers "which page did I open", top sites
/// answers "which site do I use". One store cannot answer both — key it by URL
/// and every page becomes its own tile; key it by host and the recents list
/// collapses to one row per site.
///
/// `label` is the site's name, not the last page's title. See `recordVisit`.
struct HostVisit: Codable, Identifiable, Hashable {
    var host: String
    var label: String
    var visits: Int = 1
    var lastVisit: Date = .init()

    var id: String { host }

    /// Rendered through the same `SiteEntry` row as everything else on Home.
    var asEntry: SiteEntry {
        SiteEntry(url: "https://\(host)/", title: label, visits: visits, lastVisit: lastVisit)
    }
}

/// Where a video was left, keyed by its URL.
///
/// The position lives in `UserDefaults` rather than in `ResumeEntry`, because
/// the player resumes anything it is handed — a video opened from the browser
/// or the library resumes whether or not it has a Home card. Home's entry and
/// this key are written together and have to be forgotten together: dropping
/// the card while leaving the key behind meant "Remove" did not actually
/// forget the position, and replaying the same URL still jumped mid-film.
enum ResumePosition {
    /// Stable across launches — `String.hashValue` is per-process seeded, so it
    /// must NOT be used here or cross-session resume never matches.
    static func key(_ url: String) -> String { "resume_" + url }

    static func seconds(_ url: String) -> Double {
        UserDefaults.standard.double(forKey: key(url))
    }

    static func save(_ seconds: Double, for url: String) {
        UserDefaults.standard.set(seconds, forKey: key(url))
    }

    static func forget(_ url: String) {
        UserDefaults.standard.removeObject(forKey: key(url))
    }
}

/// A partially-watched item, enough to rebuild the `MediaItem` and resume it.
struct ResumeEntry: Codable, Identifiable, Hashable {
    var url: String
    var title: String
    var position: Double = 0
    var duration: Double = 0
    var isLocal: Bool = false
    var headers: [String: String] = [:]
    var contentType: String?
    var updated: Date = .init()
    /// Frame grabbed during playback. Optional on purpose — it lives in Caches,
    /// so the system may evict it at any time and the card falls back to a glyph.
    var thumbnailPath: String?
    /// The page's own poster, which is the better picture and the one that
    /// survives.
    ///
    /// A grabbed frame only exists once something has played long enough to
    /// grab one, and it lives in Caches where the system may evict it whenever
    /// it likes - which is why most cards showed a glyph. The poster is known
    /// before the first frame and is a URL, not a file, so nothing can evict
    /// it. The frame is the fallback now, not the source.
    ///
    /// Optional, like every field added after the fact: a synthesised decoder
    /// only tolerates a missing key for an Optional property, and saved JSON
    /// from before this existed has to keep decoding.
    var poster: String?
    /// Tried when `poster` will not load.
    var posterAlt: String?
    /// Set by the liveness sweep when the link no longer answers.
    ///
    /// The entry is kept rather than deleted. A stream URL expiring does not
    /// mean the user is finished with the thing it pointed at - they can still
    /// open the page it came from and carry on - and a card disappearing on its
    /// own is indistinguishable from a bug.
    var expired: Bool?

    var isExpired: Bool { expired == true }

    /// When it was watched to its ending (see `FinishRule`). A finished entry
    /// leaves Continue Watching but keeps its position for a while.
    var finishedAt: Date?

    /// The show it is an episode of (`ShowQueue.key`).
    var show: String?
    /// Put here because the episode before it was finished; not watched yet.
    var upNext: Bool?
    /// `MediaItem.photoID`.
    var photoID: String?

    var isUpNext: Bool { upNext == true }

    /// Which Continue Watching card this is on, when it shares one.
    var card: String? { Episodes.card(show: show, title: title) }

    /// Where to send someone whose link has died.
    ///
    /// The Referer is the page the stream was found on - the browser sends it
    /// with every request precisely because the CDN demands it - so it is
    /// already stored, already correct, and needs no new plumbing. Falling back
    /// to the stream's own origin gives at least the right site.
    var sourcePage: URL? {
        let referer = headers.first { $0.key.caseInsensitiveCompare("referer") == .orderedSame }
        if let value = referer?.value, let url = URL(string: value) { return url }
        guard let stream = URL(string: url), let host = stream.host else { return nil }
        return URL(string: "\(stream.scheme ?? "https")://\(host)/")
    }

    var id: String { url }

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    var remainingSeconds: Double { max(duration - position, 0) }

    /// "45s left" · "12m left" · "1h 5m left" — matches Android's chip.
    ///
    /// **Nil when the duration is unknown**, which is not the same as nothing
    /// being left. An entry is created the moment something starts playing, so
    /// until the engine has parsed a duration this is zero — and the one-second
    /// floor below, which is there so a nearly-finished video does not claim
    /// "0s left", turned every one of those into "1s left". A live channel
    /// never gets a duration at all, so it said it forever.
    var timeLeftLabel: String? {
        guard duration > 0, remainingSeconds > 0 else { return nil }
        let total = Int(remainingSeconds)
        let minutes = total / 60
        if minutes < 1 { return "\(max(total, 1))s left" }
        let h = minutes / 60, m = minutes % 60
        return h > 0 ? "\(h)h \(m)m left" : "\(m)m left"
    }

    var mediaItem: MediaItem {
        var item = MediaItem(
            title: title,
            url: URL(string: url) ?? URL(string: "about:blank")!,
            isLocal: isLocal,
            headers: headers,
            contentType: contentType
        )
        item.photoID = photoID
        return item
    }
}

/// Something watched to the end.
///
/// Enough to draw a row and play it again, which is why it is a record rather
/// than the date it used to be: a mark cannot be listed, and a list of marks is
/// what Watch History is.
///
/// Decoded by hand, for the reason written on `IPTVSource`: the synthesised
/// decoder demands a key for every non-optional property, default or no
/// default, so the first field added after this ships would throw on every
/// record already written — and since these decode as an array, one bad record
/// loses the lot.
struct WatchedEntry: Codable, Identifiable, Hashable {
    var url: String
    var title: String
    var finished: Date = .init()
    var poster: String?
    var isLocal: Bool = false
    var headers: [String: String] = [:]
    var contentType: String?
    /// `MediaItem.photoID`.
    var photoID: String?
    /// Set when an attempt to play it found the link dead. Not swept for in
    /// the background: this list is long and mostly old, and checking all of
    /// it on every appearance would be hundreds of requests to say something
    /// nobody asked.
    var expired: Bool?

    var id: String { url }
    var isExpired: Bool { expired == true }

    var host: String {
        guard let host = URL(string: url)?.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var mediaItem: MediaItem {
        var item = MediaItem(
            title: title,
            url: URL(string: url) ?? URL(string: "about:blank")!,
            isLocal: isLocal,
            headers: headers,
            contentType: contentType
        )
        item.photoID = photoID
        return item
    }

    init(
        url: String, title: String, finished: Date = .init(), poster: String? = nil,
        isLocal: Bool = false, headers: [String: String] = [:], contentType: String? = nil,
        photoID: String? = nil
    ) {
        self.url = url
        self.title = title
        self.photoID = photoID
        self.finished = finished
        self.poster = poster
        self.isLocal = isLocal
        self.headers = headers
        self.contentType = contentType
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        url = try box.decode(String.self, forKey: .url)
        title = (try? box.decode(String.self, forKey: .title)) ?? ""
        finished = (try? box.decode(Date.self, forKey: .finished)) ?? Date()
        poster = try? box.decodeIfPresent(String.self, forKey: .poster)
        isLocal = (try? box.decode(Bool.self, forKey: .isLocal)) ?? false
        headers = (try? box.decode([String: String].self, forKey: .headers)) ?? [:]
        contentType = try? box.decodeIfPresent(String.self, forKey: .contentType)
        expired = try? box.decodeIfPresent(Bool.self, forKey: .expired)
        photoID = try? box.decodeIfPresent(String.self, forKey: .photoID)
    }
}

/// How far through something somebody is.
enum WatchState: Equatable {
    case unseen
    /// 0...1. Only ever set from a real resume point, so it is never zero.
    case partial(Double)
    case finished

    var fraction: Double {
        switch self {
        case .unseen: return 0
        case .partial(let value): return value
        case .finished: return 1
        }
    }
}

/// Home-screen state that outlives a launch: bookmarks, visit history (which
/// feeds Most Visited) and continue-watching. Mirrors what Android keeps in Room
/// — small enough here that UserDefaults JSON is the whole storage layer.
@MainActor
final class BrowsingStore: ObservableObject {
    static let shared = BrowsingStore()

    @Published private(set) var bookmarks: [SiteEntry] = []
    /// Pages set aside to watch later.
    ///
    /// The PAGE, never the stream. A detected stream URL is signed and expires
    /// in hours - which is what `pruneDeadResumes()` exists to clean up after -
    /// so a list that stored one would be a list of dead links by morning.
    /// Storing the page means opening an entry runs detection again, on
    /// whatever the site serves that day.
    @Published private(set) var watchLater: [SiteEntry] = []
    /// Per-URL, as a browser's history is: every distinct page is its own row.
    @Published private(set) var history: [SiteEntry] = []
    /// What was searched for, newest first. It goes with the history.
    @Published private(set) var searches: [String] = []
    /// Per-host, feeding Most Visited. Deliberately not capped to the history
    /// window, so a site you use constantly survives a burst of other browsing.
    @Published private(set) var hostVisits: [HostVisit] = []
    @Published private(set) var resumes: [ResumeEntry] = []
    /// What has been watched to the end, and when.
    ///
    /// Finishing something *deletes* its resume entry — which is right, a
    /// finished video has nothing to resume — and so, until this existed, the
    /// app could not tell a film watched last night from one never opened.
    /// Both were simply absent. An episode list cannot be marked up from an
    /// absence, so the fact is now recorded on the way past.
    ///
    /// Keyed by URL, like everything else here. For a panel's series that is
    /// stable: the episode id is in the path, and the credentials in it do not
    /// change between sessions.
    ///
    /// Newest first, which is the order it is read in.
    @Published private(set) var watchedLog: [WatchedEntry] = []
    /// The same URLs as a set, because `watchState` is asked once per tile in
    /// a grid that can hold a thousand of them and a linear scan of fifteen
    /// hundred records per tile is a scroll that stutters.
    private var watchedIndex: Set<String> = []

    /// Off (incognito, or the user cleared it) suppresses history writes only —
    /// bookmarks and resume points are explicit user actions and still persist.
    @Published var recordHistory = true

    private let watchLaterKey = "home_watch_later"
    private let bookmarksKey = "home_bookmarks"
    /// What the same list was called when bookmarks were called shortcuts. Read
    /// once, at first launch after the rename, so nobody loses a saved site to
    /// a change of vocabulary; written back under the new key immediately, and
    /// never read again after that.
    private let legacyBookmarksKey = "home_shortcuts"
    private let historyKey = "home_history"
    private let searchesKey = "address_searches"
    private let hostVisitsKey = "home_host_visits"
    private let resumeKey = "home_resume"
    private let watchedKey = "home_watched"

    private let historyLimit = 300
    private let hostVisitLimit = 60
    private let resumeLimit = 30
    /// Far more than the thirty resume points, because a mark costs a URL and
    /// a date and a season of television is forty of them. Old ones fall off
    /// the end by date.
    private let watchedLimit = 1500

    /// Last URL passed to `recordVisit`, so the browser's two calls per page
    /// (URL first, title once it lands) count as a single visit.
    private var lastRecordedURL: String?

    private init() {
        if let saved: [SiteEntry] = Self.load(bookmarksKey) {
            bookmarks = saved
        } else if let inherited: [SiteEntry] = Self.load(legacyBookmarksKey) {
            bookmarks = inherited
            Self.save(inherited, bookmarksKey)
            UserDefaults.standard.removeObject(forKey: legacyBookmarksKey)
        }
        // Titles saved before the entity decoder existed still read `&#8211;`
        // where the site meant a dash. Repaired in place, once, rather than
        // decoded on every draw.
        let repaired = bookmarks.map { entry -> SiteEntry in
            var copy = entry
            copy.title = SiteTitle.clean(entry.title)
            return copy
        }
        if repaired != bookmarks {
            bookmarks = repaired
            Self.save(bookmarks, bookmarksKey)
        }
        history = Self.load(historyKey) ?? []
        searches = Self.load(searchesKey) ?? []
        watchLater = Self.load(watchLaterKey) ?? []
        resumes = Self.load(resumeKey) ?? []
        // Once: entries from before `finishedAt` that already sit in their
        // ending were left at the credits.
        let finishKey = "home_resume_finish_rule"
        if !UserDefaults.standard.bool(forKey: finishKey) {
            resumes = resumes.map { entry in
                var copy = entry
                if entry.duration > 0,
                   entry.position >= FinishRule.zoneStart(entry.duration, creditsStart: nil) {
                    copy.finishedAt = entry.updated
                }
                return copy
            }
            Self.save(resumes, resumeKey)
            UserDefaults.standard.set(true, forKey: finishKey)
        }
        // Finished entries are kept two weeks, in case the guess was wrong.
        let finishedCutoff = Date().addingTimeInterval(-14 * 24 * 60 * 60)
        for entry in resumes where entry.finishedAt != nil && entry.updated < finishedCutoff {
            ResumeThumbnails.remove(entry.thumbnailPath)
            ResumePosition.forget(entry.url)
        }
        resumes.removeAll { $0.finishedAt != nil && $0.updated < finishedCutoff }
        watchedLog = Self.load(watchedKey) ?? []
        watchedIndex = Set(watchedLog.map(\.url))
        hostVisits = Self.load(hostVisitsKey) ?? Self.seedHostVisits(from: history)

        // One-time: clear out what the start page banked before it stopped
        // counting. Every launch and every web-view rebuild had recorded a
        // visit, so on an install of any age Google is sitting at the top of
        // Most Visited with a count nobody earned. Both lists, because the
        // history rows are what the tally would be re-seeded from.
        let purgeKey = "home_purged_own_search"
        if !UserDefaults.standard.bool(forKey: purgeKey) {
            let keptHistory = history.filter {
                URL(string: $0.url).map { !Self.isOwnSearch($0) } ?? true
            }
            if keptHistory.count != history.count {
                history = keptHistory
                Self.save(history, historyKey)
            }
            let keptHosts = hostVisits.filter { $0.host != "google.com" }
            if keptHosts.count != hostVisits.count {
                hostVisits = keptHosts
                Self.save(hostVisits, hostVisitsKey)
            }
            UserDefaults.standard.set(true, forKey: purgeKey)
        }

        // Once: a file server's address used to be saved with its password in it.
        let signInKey = "home_sign_ins_in_keychain"
        if !UserDefaults.standard.bool(forKey: signInKey) {
            moveSignIns()
            UserDefaults.standard.set(true, forKey: signInKey)
        }
    }

    /// Takes file-server passwords out of everything saved, and to the Keychain.
    func moveSignIns() {
        func moved<Entry>(_ entries: [Entry], _ url: WritableKeyPath<Entry, String>) -> [Entry] {
            var seen: Set<String> = []
            return entries.compactMap { entry in
                var entry = entry
                entry[keyPath: url] = FileSignIn.keeping(entry[keyPath: url])
                return seen.insert(entry[keyPath: url]).inserted ? entry : nil
            }
        }
        resumes = moved(resumes, \.url)
        watchLater = moved(watchLater, \.url)
        watchedLog = moved(watchedLog, \.url)
        watchedIndex = Set(watchedLog.map(\.url))
        persistResumes()
        persistWatchLater()
        persistWatched()
        let defaults = UserDefaults.standard
        let prefix = ResumePosition.key("")
        for (key, seconds) in defaults.dictionaryRepresentation() where key.hasPrefix(prefix) {
            let url = String(key.dropFirst(prefix.count))
            let bare = FileSignIn.keeping(url)
            guard bare != url else { continue }
            defaults.set(seconds, forKey: ResumePosition.key(bare))
            defaults.removeObject(forKey: key)
        }
    }

    /// First run after the split: derive the tally from whatever history the
    /// install already has, so Most Visited is populated rather than empty.
    private static func seedHostVisits(from entries: [SiteEntry]) -> [HostVisit] {
        var merged: [String: HostVisit] = [:]
        for entry in entries {
            let key = entry.host
            guard var existing = merged[key] else {
                merged[key] = HostVisit(
                    host: key,
                    label: entry.title.isEmpty ? key : entry.title,
                    visits: entry.visits,
                    lastVisit: entry.lastVisit
                )
                continue
            }
            existing.visits += entry.visits
            existing.lastVisit = max(existing.lastVisit, entry.lastVisit)
            if existing.label == key, !entry.title.isEmpty, entry.title != key {
                existing.label = entry.title
            }
            merged[key] = existing
        }
        return Array(merged.values)
    }

    // MARK: derived lists

    /// One tile per site, most-visited first; ties broken by recency so a fresh
    /// install still ranks. Drawn from the host tally, not from history — that
    /// is the whole point of keeping the two apart. See `MostVisited`.
    var mostVisited: [SiteEntry] { MostVisited.sites(hostVisits).map(\.asEntry) }

    /// Per-page, newest first — the address bar wants the actual page you were
    /// on, not the site it belonged to.
    var recentlyVisited: [SiteEntry] {
        history.sorted { $0.lastVisit > $1.lastVisit }
    }

    /// Newest first, with everything expired swept to the end.
    ///
    /// A dead card is still worth keeping - the page it came from usually still
    /// works - but it is not what someone scanning this row is looking for, and
    /// leaving them interleaved by date puts dead cards in front of live ones.
    ///
    /// A show has one card, whatever number of its episodes is part-way through.
    var continueWatching: [ResumeEntry] {
        Episodes.onePerShow(
            resumes, card: { $0.card }, playedAt: { $0.updated }, finished: { $0.finishedAt != nil }
        ).sorted {
            if $0.isExpired != $1.isExpired { return !$0.isExpired }
            return $0.updated > $1.updated
        }
    }

    var expiredWatching: [ResumeEntry] { continueWatching.filter(\.isExpired) }

    /// The last page this person was on, for Home's "carry on" card.
    ///
    /// Read off history rather than stored separately, which gets three things
    /// right for free: private browsing writes no history and so leaves no
    /// card, Clear History clears the card with it, and there is no second copy
    /// of the same fact to keep in step. The browser is not reopened on that
    /// page — it is offered, which is a different thing: an app that silently
    /// reloads a site on launch spends somebody's data on a guess.
    var lastVisited: SiteEntry? {
        history.max { $0.lastVisit < $1.lastVisit }
    }

    // MARK: bookmarks

    func isBookmark(_ url: String) -> Bool {
        bookmarks.contains { $0.url == url }
    }

    func addBookmark(url: String, title: String) {
        guard !url.isEmpty, !isBookmark(url) else { return }
        bookmarks.append(SiteEntry(url: url, title: title.isEmpty ? url : title))
        persistBookmarks()
    }

    func removeBookmark(url: String) {
        bookmarks.removeAll { $0.url == url }
        persistBookmarks()
    }

    /// Only for Erase and Exit. Nothing else should wipe a list the user built
    /// on purpose, which is why there is no "clear all" on the Bookmarks sheet.
    func clearBookmarks() {
        bookmarks.removeAll()
        persistBookmarks()
    }

    func updateBookmark(original: String, title: String, url: String) {
        guard let i = bookmarks.firstIndex(where: { $0.url == original }) else { return }
        bookmarks[i].title = title
        bookmarks[i].url = url
        persistBookmarks()
    }

    func moveBookmarks(from source: IndexSet, to destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
        persistBookmarks()
    }

    // MARK: watch later

    func isWatchLater(_ url: String) -> Bool {
        watchLater.contains { $0.url == url }
    }

    /// Newest first: this is a queue of intentions, and the one just added is
    /// the one being thought about.
    func addWatchLater(
        url: String,
        title: String,
        poster: String? = nil,
        posterAlt: String? = nil,
        isLocal: Bool = false,
        isStream: Bool = false
    ) {
        guard !url.isEmpty else { return }
        watchLater.removeAll { $0.url == url }
        watchLater.insert(
            SiteEntry(
                url: url,
                title: title.isEmpty ? url : title,
                poster: poster,
                posterAlt: posterAlt,
                isLocal: isLocal ? true : nil,
                isStream: isStream ? true : nil
            ),
            at: 0
        )
        persistWatchLater()
    }

    /// Sets a film or an episode of a playlist aside, or takes it off again.
    func toggleWatchLater(_ item: MediaItem) {
        let address = item.url.absoluteString
        if isWatchLater(address) {
            removeWatchLater(url: address)
        } else {
            addWatchLater(
                url: address, title: item.title, poster: item.thumbnailURL?.absoluteString, isStream: true
            )
        }
    }

    func removeWatchLater(url: String) {
        watchLater.removeAll { $0.url == url }
        persistWatchLater()
    }

    func moveWatchLater(from source: IndexSet, to destination: Int) {
        watchLater.move(fromOffsets: source, toOffset: destination)
        persistWatchLater()
    }

    func clearWatchLater() {
        watchLater.removeAll()
        persistWatchLater()
    }

    // MARK: history

    /// One page view. Repeat visits to the same URL bump the counter rather than
    /// adding a row, which is what makes Most Visited meaningful. The browser
    /// calls this twice per page (URL first, title once WebKit has it), so a
    /// repeat of the URL just landed on only refreshes the title.
    func recordVisit(url: URL, title: String) {
        guard recordHistory else { return }
        guard let scheme = url.scheme, scheme.hasPrefix("http"), let rawHost = url.host else { return }
        guard !Self.isOwnSearch(url) else {
            recordSearch(url)
            return
        }

        let key = url.absoluteString
        let isRestatement = key == lastRecordedURL
        lastRecordedURL = key

        // History: one row per page, as a browser's history is. The title
        // arrives in a second call once the page reports it, which must refresh
        // the row rather than count another visit.
        if let i = history.firstIndex(where: { $0.url == key }) {
            if !isRestatement { history[i].visits += 1 }
            history[i].lastVisit = Date()
            if !title.isEmpty { history[i].title = title }
        } else {
            history.append(SiteEntry(url: key, title: title.isEmpty ? (url.host ?? key) : title))
        }
        if history.count > historyLimit {
            // Recency alone here: the visit-weighted ranking belongs to the host
            // tally, which is uncapped, so trimming history cannot cost a
            // frequently-used site its tile.
            history = Array(history.sorted { $0.lastVisit > $1.lastVisit }.prefix(historyLimit))
        }
        persistHistory()

        bumpHost(rawHost, title: title, isRoot: url.path.isEmpty || url.path == "/", counts: !isRestatement)
    }

    private func recordSearch(_ url: URL) {
        // The next page of one search is not another.
        guard let words = SearchEngine.words(of: url), searches.first != words else { return }
        searches.removeAll { $0.caseInsensitiveCompare(words) == .orderedSame }
        searches.insert(words, at: 0)
        searches = Array(searches.prefix(30))
        persistSearches()
    }

    func removeSearch(_ words: String) {
        searches.removeAll { $0 == words }
        persistSearches()
    }

    /// A site that could not be reached is not a visit. Its address was written
    /// down when the page began to load, before anybody knew.
    func visitFailed(url: URL) {
        let key = url.absoluteString
        guard key == lastRecordedURL else { return }
        lastRecordedURL = nil
        if let i = history.firstIndex(where: { $0.url == key }) {
            if history[i].visits > 1 { history[i].visits -= 1 } else { history.remove(at: i) }
            persistHistory()
        }
        if let host = url.host.map(MostVisited.bare), let i = hostVisits.firstIndex(where: { $0.host == host }) {
            if hostVisits[i].visits > 1 { hostVisits[i].visits -= 1 } else { hostVisits.remove(at: i) }
            persistHostVisits()
        }
    }

    /// Gives a history row the page's artwork once the page reports it, so
    /// Continue browsing shows the page rather than the site's icon.
    func recordPoster(url: URL, poster: URL?, alternate: URL?) {
        guard recordHistory, let poster,
              let i = history.firstIndex(where: { $0.url == url.absoluteString }),
              history[i].poster != poster.absoluteString
        else { return }
        history[i].poster = poster.absoluteString
        history[i].posterAlt = alternate?.absoluteString
        persistHistory()
    }

    /// The app's own plumbing, wearing a URL.
    ///
    /// Two things reach `recordVisit` that nobody chose to visit. The browser
    /// opens on the search engine and returns to it after every rebuild, so it banked a
    /// visit on launch, on every private-mode switch and on every settings
    /// toggle - enough to sit permanently at the top of Most Visited without
    /// anyone ever going there. And typing anything that is not an address
    /// becomes a page of its results, which is this app's search box
    /// doing its job, not a site someone browsed to.
    ///
    /// Anything else on Google still counts: Maps, Drive, a link followed out
    /// of a result page.
    private static func isOwnSearch(_ url: URL) -> Bool {
        SearchEngine.isFrontPage(url) || SearchEngine.words(of: url) != nil
    }

    /// The Most Visited side of a visit.
    ///
    /// `label` deliberately prefers the site's own front page. Taking whichever
    /// title came last renames a site's tile to "Episode 4" or "Player" — the
    /// tile names a site, not the last thing you opened on it. A deep page's
    /// title is still better than nothing, so it fills a placeholder.
    private func bumpHost(_ rawHost: String, title: String, isRoot: Bool, counts: Bool) {
        let host = MostVisited.bare(rawHost)
        guard !host.isEmpty else { return }

        if let i = hostVisits.firstIndex(where: { $0.host == host }) {
            if counts { hostVisits[i].visits += 1 }
            hostVisits[i].lastVisit = Date()
            if !title.isEmpty, title != host,
               isRoot || hostVisits[i].label == host || MostVisited.isFailedTitle(hostVisits[i].label) {
                hostVisits[i].label = title
            }
        } else {
            hostVisits.append(
                HostVisit(host: host, label: title.isEmpty ? host : title)
            )
        }
        if hostVisits.count > hostVisitLimit {
            hostVisits = Array(
                hostVisits.sorted {
                    $0.visits == $1.visits ? $0.lastVisit > $1.lastVisit : $0.visits > $1.visits
                }.prefix(hostVisitLimit)
            )
        }
        persistHostVisits()
    }

    /// Removing one page leaves the site's tile alone — the user dismissed a
    /// row from recents, not a site they use. Dismissing a tile is the separate
    /// `removeHostVisit`.
    func removeHistory(url: String) {
        history.removeAll { $0.url == url }
        persistHistory()
    }

    func removeHostVisit(host: String) {
        // Its phone twin counts towards the same tile, and would bring it back.
        hostVisits.removeAll { MostVisited.site($0.host) == MostVisited.site(host) }
        persistHostVisits()
    }

    /// "Clear history" means both, as it does in a browser: leaving the tiles
    /// behind would still show where the user had been.
    /// Both lists, for the one-tap Clear History that the address screen and
    /// the browser still offer. Clear Data takes them separately.
    func clearHistory() {
        clearBrowsingHistory()
        clearMostVisited()
    }

    func clearBrowsingHistory() {
        history.removeAll()
        persistHistory()
        searches.removeAll()
        persistSearches()
    }

    /// Most Visited is a tally of hosts, not a list of pages, and someone who
    /// wants the pages gone does not necessarily want the ranking reset - so
    /// Clear Data lets them go separately even though Clear History takes both.
    func clearMostVisited() {
        hostVisits.removeAll()
        persistHostVisits()
    }

    // MARK: continue watching

    /// Called when playback starts, so an item shows up on Home even if the user
    /// leaves before the first position save.
    func beginWatching(_ item: MediaItem) {
        guard !item.isPrivate else { return }
        let key = item.url.absoluteString
        let show = ShowQueues.shared.queue(for: key)?.key
        followPhoto(item)
        if let i = resumes.firstIndex(where: { $0.url == key }) {
            resumes[i].title = item.title
            resumes[i].photoID = item.photoID ?? resumes[i].photoID
            resumes[i].show = show ?? resumes[i].show
            // An episode seen to its end and opened again leaves the show's card
            // on the next one until some of it has been watched.
            if resumes[i].finishedAt == nil || resumes[i].show == nil { resumes[i].updated = Date() }
            // Playing it proves the link answers, whatever a sweep concluded
            // earlier.
            resumes[i].expired = nil
            // Only fill a gap. An entry that already has a poster keeps it -
            // a later play may arrive with none, and losing a good picture to
            // an empty field is worse than never having had one.
            if resumes[i].poster == nil {
                resumes[i].poster = item.thumbnailURL?.absoluteString
                resumes[i].posterAlt = item.thumbnailAlternateURL?.absoluteString
            }
        } else {
            resumes.append(
                ResumeEntry(
                    url: key,
                    title: item.title,
                    isLocal: item.isLocal,
                    headers: item.headers,
                    contentType: item.contentType,
                    poster: item.thumbnailURL?.absoluteString,
                    posterAlt: item.thumbnailAlternateURL?.absoluteString,
                    show: show,
                    photoID: item.photoID
                )
            )
        }
        trimResumes()
        persistResumes()
    }

    /// Photos may keep a video at another address than last time (after an edit,
    /// say). Its card and its place move there, or it would start again beside
    /// the old one.
    private func followPhoto(_ item: MediaItem) {
        let key = item.url.absoluteString
        guard let id = item.photoID, !resumes.contains(where: { $0.url == key }),
              let i = resumes.firstIndex(where: {
                  if let its = $0.photoID { return its == id }
                  // From before identifiers were kept.
                  return $0.title == item.title && LocalVideosModel.isLibrary($0.mediaItem)
              })
        else { return }
        let place = ResumePosition.seconds(resumes[i].url)
        if place > 0 { ResumePosition.save(place, for: key) }
        ResumePosition.forget(resumes[i].url)
        resumes[i].url = key
    }

    /// `entry` is finished: its show's card moves on to the episode after it.
    /// One already part-way through keeps its place.
    ///
    /// Not for an address that carries a sign-in (a file server's): nobody has
    /// opened the next one, and a password is not written down for a guess.
    private func offerNext(after entry: ResumeEntry) {
        guard let show = ShowQueues.shared.queue(for: entry.url), let next = show.after(entry.url),
              URL(string: next.url)?.user == nil
        else { return }
        var card = resumes.first { $0.url == next.url }
            ?? ResumeEntry(
                url: next.url, title: next.title, isLocal: entry.isLocal,
                headers: entry.headers, poster: next.art
            )
        // Being watched again: from the top.
        if card.finishedAt != nil {
            card.finishedAt = nil
            card.position = 0
            card.duration = 0
        }
        card.show = show.key
        card.upNext = card.position > 0 ? nil : true
        // Always after the episode it follows.
        card.updated = max(Date(), entry.updated.addingTimeInterval(0.001))
        resumes.removeAll { $0.url == next.url }
        resumes.append(card)
        trimResumes()
    }

    private var finishTracker = FinishTracker()

    /// The stream's chapters, once the player has read them: a credits chapter
    /// is the best answer to where the ending starts.
    func setChapters(_ chapters: [HLSExtras.Chapter], url: URL) {
        finishTracker.setChapters(chapters.map { ($0.start, $0.title) }, for: url.absoluteString)
    }

    /// Position update from the player. A finished item drops off the row
    /// instead of sitting there at 100%.
    ///
    /// The three cases below are deliberately separate. Collapsing them into
    /// one "save if in range, else delete" is what emptied the row entirely:
    /// the first tick of every playback arrives with duration still 0 (VLC has
    /// not parsed it) or position under the threshold, so it deleted the entry
    /// `beginWatching` had just created — and the guard then stopped anything
    /// from bringing it back for the rest of the session.
    func updateWatching(url: URL, position: Double, duration: Double) {
        let key = url.absoluteString
        guard let i = resumes.firstIndex(where: { $0.url == key }) else { return }

        // Nothing known yet. Leave the entry alone rather than reading the
        // absence of a duration as "finished".
        guard duration > 0 else { return }

        let finished = finishTracker.sample(key: key, position: position, duration: duration)

        if position > 15, let show = resumes[i].show { ShowQueues.shared.keep(show) }

        // Ran to the very end — drop it, and remember that it got there. An
        // episode stays, marked finished, so its show's card knows what was
        // watched last.
        if position >= duration - FinishRule.endSlack, resumes[i].show != nil {
            if resumes[i].finishedAt == nil { markWatched(resumes[i]) }
            resumes[i].finishedAt = Date()
            resumes[i].upNext = nil
            resumes[i].position = duration
            resumes[i].duration = duration
            resumes[i].updated = Date()
            ResumePosition.forget(key)
            offerNext(after: resumes[i])
            persistResumes()
            return
        }
        if position >= duration - FinishRule.endSlack {
            let completed = resumes[i]
            ResumeThumbnails.remove(completed.thumbnailPath)
            resumes.remove(at: i)
            ResumePosition.forget(key)
            markWatched(completed)
            persistResumes()
            return
        }

        // Too early to be worth resuming from, but the item is legitimately
        // being watched: keep it on Home, just without a position, so it starts
        // from the beginning if tapped.
        guard position > 15 else { return }

        resumes[i].upNext = nil
        resumes[i].position = position
        resumes[i].duration = duration
        resumes[i].updated = Date()
        switch finished {
        case true?:
            if resumes[i].finishedAt == nil {
                resumes[i].finishedAt = Date()
                markWatched(resumes[i])
            }
        case false?:
            resumes[i].finishedAt = nil
        case nil:
            break
        }
        if resumes[i].finishedAt != nil { offerNext(after: resumes[i]) }
        persistResumes()
    }

    /// Attach a captured frame. Separate from `updateWatching` because the
    /// snapshot lands asynchronously, well after the position that triggered it.
    func setThumbnail(url: URL, path: String) {
        let key = url.absoluteString
        guard let i = resumes.firstIndex(where: { $0.url == key }) else { return }
        resumes[i].thumbnailPath = path
        persistResumes()
    }

    /// Drops the resume entries whose links have died, and answers with how
    /// many went. Called when Home appears.
    ///
    /// Continue Watching remembers a URL, and a browser stream's URL is a
    /// token with an expiry on it — a day later the same address is a 404, and
    /// the card is an invitation to a video that cannot play. A saved video's
    /// is dead once its file is gone; one of the library's is left alone (see
    /// `isAlive`).
    ///
    /// Fail-safe, exactly like `StreamProbe`: a refusal or a network error
    /// keeps the entry. Deleting someone's place in a film because the Wi-Fi
    /// dropped is a far worse failure than showing one dead card.
    @discardableResult
    func pruneDeadResumes() async -> Int {
        let snapshot = resumes
        guard !snapshot.isEmpty else { return 0 }

        var dead: [String] = []
        await withTaskGroup(of: (String, Bool).self) { group in
            for entry in snapshot {
                let item = entry.mediaItem
                group.addTask { (entry.url, await Self.isAlive(item)) }
            }
            for await (url, alive) in group where !alive { dead.append(url) }
        }

        // Marked, not removed. A card that deletes itself while someone is
        // looking at the screen reads as a bug, and the page behind a dead
        // stream URL is usually still there to be opened again.
        for url in dead {
            guard let i = resumes.firstIndex(where: { $0.url == url }) else { continue }
            resumes[i].expired = true
        }
        // And anything that answered is alive again - a link can come back,
        // and a card that stayed greyed out after it did would be a lie.
        let deadSet = Set(dead)
        for i in resumes.indices where !deadSet.contains(resumes[i].url) {
            resumes[i].expired = nil
        }
        persistResumes()
        return dead.count
    }

    func markExpired(url: String) {
        guard let i = resumes.firstIndex(where: { $0.url == url }) else { return }
        resumes[i].expired = true
        persistResumes()
    }

    /// Clears out the dead and leaves everything still playable.
    func removeExpiredWatching() {
        for entry in expiredWatching { removeCard(entry) }
    }

    /// What to play for something watched before, or nil when it is gone. Asked
    /// before opening: a dead link in the player is a black screen.
    ///
    /// A library video is asked for again. The file it was last time is still
    /// there, but only the launch that asked for it may read it, so the player
    /// opened on nothing.
    static func playable(_ item: MediaItem, seconds: Double = 0) async -> MediaItem? {
        if LocalVideosModel.isLibrary(item) {
            return await LocalVideosModel.askedAgain(item, seconds: seconds)
        }
        return await isAlive(item) ? item : nil
    }

    /// Whether there is still something at the address. A library video counts as
    /// there: only asking for it would tell, and that can mean fetching it.
    nonisolated private static func isAlive(_ item: MediaItem) async -> Bool {
        if LocalVideosModel.isLibrary(item) { return true }
        if item.isLocal || item.url.isFileURL {
            return FileManager.default.isReadableFile(atPath: item.url.path)
        }
        return await StreamProbe.isAlive(url: item.url, headers: item.headers)
    }

    /// Empties Continue Watching. The videos and their files are untouched —
    /// only the resume points go, which is what the confirmation says.
    func clearWatching() {
        for entry in resumes {
            ResumeThumbnails.remove(entry.thumbnailPath)
            ResumePosition.forget(entry.url)
        }
        resumes.removeAll()
        persistResumes()
    }

    /// How far through something is, for a list that wants to say so.
    ///
    /// Three states rather than a number, because they are three different
    /// things to draw and a bare `0.0` cannot tell "not started" from
    /// "finished".
    func watchState(_ url: String) -> WatchState {
        if watchedIndex.contains(url) { return .finished }
        guard let entry = resumes.first(where: { $0.url == url }),
              entry.progress > 0.01
        else { return .unseen }
        return .partial(entry.progress)
    }

    /// Recorded from the resume entry being deleted, which already holds
    /// everything a row needs.
    func markWatched(_ entry: ResumeEntry) {
        record(
            WatchedEntry(
                url: entry.url, title: entry.title, poster: entry.poster,
                isLocal: entry.isLocal, headers: entry.headers,
                contentType: entry.contentType, photoID: entry.photoID
            )
        )
    }

    /// Marked by hand — the episode list's context menu, for something watched
    /// somewhere else.
    func markWatched(_ item: MediaItem) {
        record(
            WatchedEntry(
                url: item.url.absoluteString, title: item.title,
                poster: item.thumbnailURL?.absoluteString, isLocal: item.isLocal,
                headers: item.headers, contentType: item.contentType, photoID: item.photoID
            )
        )
    }

    private func record(_ entry: WatchedEntry) {
        // Moved to the top rather than duplicated: watching something twice is
        // one thing in history, most recently at the second time.
        watchedLog.removeAll { $0.url == entry.url }
        watchedLog.insert(entry, at: 0)
        if watchedLog.count > watchedLimit { watchedLog.removeLast(watchedLog.count - watchedLimit) }
        watchedIndex = Set(watchedLog.map(\.url))
        persistWatched()
    }

    /// Lets somebody undo a mark the player got wrong — a stream whose
    /// duration was nonsense, say, which can finish itself a second in.
    func unmarkWatched(_ url: String) {
        guard watchedIndex.contains(url) else { return }
        watchedLog.removeAll { $0.url == url }
        watchedIndex.remove(url)
        persistWatched()
    }

    /// The link was dead when somebody tried to play it again. Kept, like a
    /// dead resume card is kept: the page it came from usually still works,
    /// and a row vanishing under a finger is indistinguishable from a bug.
    func markWatchedExpired(url: String) {
        guard let index = watchedLog.firstIndex(where: { $0.url == url }) else { return }
        watchedLog[index].expired = true
        persistWatched()
    }

    func clearWatchedMarks() {
        guard !watchedLog.isEmpty else { return }
        watchedLog.removeAll()
        watchedIndex.removeAll()
        persistWatched()
    }

    private func persistWatched() { Self.save(watchedLog, watchedKey) }

    /// Drops an entry that never got anywhere.
    ///
    /// `beginWatching` records the moment a player opens, so that leaving
    /// after thirty seconds still leaves a card on Home. The cost is that a
    /// link which fails on contact leaves one too — a card promising to resume
    /// something that has never played a frame. This removes exactly those:
    /// no position, which means no playback ever reported one.
    func discardUnplayed(url: URL) {
        let key = url.absoluteString
        guard let index = resumes.firstIndex(where: { $0.url == key }),
              resumes[index].position <= 0, !resumes[index].isUpNext
        else { return }
        ResumeThumbnails.remove(resumes[index].thumbnailPath)
        resumes.remove(at: index)
        ResumePosition.forget(key)
        persistResumes()
    }

    /// Takes a card off the row: all of a show's episodes, or an older one's
    /// would come back in its place.
    func removeCard(_ entry: ResumeEntry) {
        let card = entry.card
        let urls = card == nil ? [entry.url] : resumes.filter { $0.card == card }.map(\.url)
        for url in urls { removeWatching(url: url) }
    }

    func removeWatching(url: String) {
        for entry in resumes where entry.url == url {
            ResumeThumbnails.remove(entry.thumbnailPath)
        }
        resumes.removeAll { $0.url == url }
        // The saved position goes with the card. Without this, removing an
        // entry only hid it: the same URL played again still resumed from where
        // it was, which is not what Remove says it does.
        ResumePosition.forget(url)
        persistResumes()
    }

    private func trimResumes() {
        guard resumes.count > resumeLimit else { return }
        // Finished entries give up their slot before anything still being watched.
        let kept = Array(resumes.sorted {
            if ($0.finishedAt == nil) != ($1.finishedAt == nil) { return $0.finishedAt == nil }
            return $0.updated > $1.updated
        }.prefix(resumeLimit))
        // Drop the frames of everything that fell off, or Caches grows forever.
        let keptURLs = Set(kept.map(\.url))
        for entry in resumes where !keptURLs.contains(entry.url) {
            ResumeThumbnails.remove(entry.thumbnailPath)
        }
        resumes = kept
    }

    // MARK: storage

    private func persistBookmarks() { Self.save(bookmarks, bookmarksKey) }
    private func persistWatchLater() { Self.save(watchLater, watchLaterKey) }
    private func persistHistory() { Self.save(history, historyKey) }
    private func persistSearches() { Self.save(searches, searchesKey) }
    private func persistHostVisits() { Self.save(hostVisits, hostVisitsKey) }
    private func persistResumes() { Self.save(resumes, resumeKey) }

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
