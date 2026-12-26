import Foundation

/// A playlist somebody pays for, as they entered it.
///
/// Three ways in, two code paths.
///
/// - **M3U** — one long URL with the credentials already in its query. Older
///   providers, and anything somebody assembled themselves.
/// - **Xtream** — server, username, password. The API nearly every panel
///   speaks.
/// - **Dispatcharr** — the same API. Dispatcharr's output modes are M3U,
///   XMLTV, Xtream Codes and HDHomeRun, so a Dispatcharr box *is* an Xtream
///   server here.
///
/// Dispatcharr is a separate choice anyway, and that is a deliberate piece of
/// duplication. Somebody running one is looking for the word "Dispatcharr";
/// making them work out that it is Xtream underneath is making them do our
/// filing. The code behind the two is one client — see `usesXtream`.
///
/// Signing in beats an M3U wherever it is offered: the panel hands over
/// categories as names rather than numbers, says when the subscription
/// expires, and costs two small JSON calls instead of a multi-megabyte
/// download.
struct IPTVSource: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case m3u, xtream, dispatcharr
        var id: String { rawValue }

        /// Both of these talk to the same client.
        var usesXtream: Bool { self != .m3u }

        var label: String {
            switch self {
            case .m3u: return "M3U"
            case .xtream: return "Xtream"
            case .dispatcharr: return "Dispatcharr"
            }
        }

        var detail: String {
            switch self {
            case .m3u:
                return "The single playlist address your provider sent you"
            case .xtream:
                return "Xtream Codes panel — server, username and password"
            case .dispatcharr:
                return "Your own Dispatcharr server and its sign-in"
            }
        }

        /// Under the fields, where the wording has to differ even though the
        /// request does not.
        var help: String {
            switch self {
            case .m3u:
                return ""
            case .xtream:
                return "The server is the part before the username, like http://example.com:8080. The password is kept in the iOS keychain on this device."
            case .dispatcharr:
                return "The address of your Dispatcharr server, like http://192.168.1.10:9191, and the username and password of a Dispatcharr user. Panura uses its Xtream Codes output. The password is kept in the iOS keychain on this device."
            }
        }
    }

    var id: UUID = UUID()
    var name: String = ""
    var kind: Kind = .xtream
    /// The M3U address, for `.m3u`.
    var address: String = ""
    /// The panel, for `.xtream`. Scheme and port optional — see
    /// `XtreamClient.normalised`.
    var host: String = ""
    var username: String = ""

    /// Where the password is kept. The record never holds one.
    var credentialKey: String { "iptv." + id.uuidString }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { return trimmed }
        let source = kind.usesXtream ? (XtreamClient.normalised(host) ?? "") : address
        return URL(string: source)?.host ?? "Playlist"
    }

    /// What the row under the name shows. Never the password, and for an M3U
    /// never the query either — that *is* the credentials.
    var subtitle: String {
        guard kind.usesXtream else {
            guard let url = URL(string: address), let host = url.host else { return address }
            return host + url.path
        }
        let server = XtreamClient.normalised(host) ?? host
        return username.isEmpty ? server : "\(username) · \(server)"
    }

    var isComplete: Bool {
        guard kind.usesXtream else {
            return url != nil && !address.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return XtreamClient.normalised(host) != nil && !username.isEmpty
    }

    var url: URL? { URL(string: address.trimmingCharacters(in: .whitespaces)) }

    init() {}

    /// Every field optional on the way in.
    ///
    /// The synthesised decoder requires a key for every non-optional property
    /// whatever default it was given, so adding one field to this struct throws
    /// on every record written before it existed — and because these are
    /// decoded as an array, one bad record loses the lot. Somebody who added a
    /// playlist yesterday would have opened the app today to find it gone.
    /// Written out once here, and the next field added costs nothing.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try values.decodeIfPresent(Kind.self, forKey: .kind) ?? .m3u
        address = try values.decodeIfPresent(String.self, forKey: .address) ?? ""
        host = try values.decodeIfPresent(String.self, forKey: .host) ?? ""
        username = try values.decodeIfPresent(String.self, forKey: .username) ?? ""
    }
}

/// The playlists, their channels, and how old the channels are.
///
/// **The list is cached and re-read rather than re-fetched.** A provider's M3U
/// is commonly several megabytes and ten thousand channels; pulling it on every
/// launch is somebody's data allowance spent to learn nothing changed. The
/// downloaded text is kept in Caches and re-parsed, which takes milliseconds,
/// and only goes back to the network when it is older than `freshness` or the
/// user asks.
///
/// Caches rather than Documents on purpose: it is somebody else's data, it can
/// always be fetched again, and iOS is welcome to delete it under pressure.
@MainActor
final class IPTVStore: ObservableObject {
    static let shared = IPTVStore()

    @Published private(set) var sources: [IPTVSource] = []
    /// The playlist being looked at, or nil for the list of playlists.
    @Published private(set) var open: IPTVSource?
    @Published private(set) var channels: [M3UChannel] = []
    @Published private(set) var movies: [M3UChannel] = []
    @Published private(set) var series: [XtreamSeries] = []
    /// Which of the three lists is on screen.
    @Published var section: Section = .live
    @Published private(set) var isLoading = false
    @Published private(set) var failure: String?
    /// When the open playlist's channels were downloaded.
    @Published private(set) var fetchedAt: Date?
    /// Open, but holding nothing: the catalogue is more than a day past its
    /// last refresh, so it is not read from cache and not fetched. The screen
    /// shows a refresh and nothing else. See `ServerRefresh`.
    @Published private(set) var expired = false
    /// What the panel said about the subscription, when it was asked.
    @Published private(set) var account: XtreamClient.Account?

    /// What a panel carries. An M3U address has only the first.
    enum Section: String, CaseIterable, Identifiable {
        case live, movies, series
        var id: String { rawValue }
        /// Its place among the tabs.
        var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

        var label: String {
            switch self {
            case .live: return "Live"
            case .movies: return "Movies"
            case .series: return "Series"
            }
        }
    }

    /// Three hours. Long enough that a normal evening never refetches, short
    /// enough that a provider's overnight changes are picked up next day.
    static let freshness: TimeInterval = 3 * 60 * 60

    private static let key = "iptv_sources"

    private init() {
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode([IPTVSource].self, from: data)
        else { return }
        sources = saved
    }

    var isStale: Bool {
        guard let fetchedAt else { return true }
        return Date().timeIntervalSince(fetchedAt) > Self.freshness
    }

    /// The rows the section on screen is made of.
    var listed: [M3UChannel] { section == .movies ? movies : channels }

    /// Whether this account has films and series at all. An M3U address is a
    /// channel list and nothing else, so the switcher does not appear for one.
    var hasCatalogue: Bool { open?.kind.usesXtream == true }

    /// Something came back to show — what the server ad waits for.
    var hasListing: Bool { !channels.isEmpty || !movies.isEmpty || !series.isEmpty }

    /// Every group in the section on screen, and how many are in it.
    var groupSizes: [String: Int] {
        M3UPlaylist.sizes(section == .series ? series.map(\.group) : listed.map(\.group))
    }

    // MARK: playlists

    func save(_ source: IPTVSource) {
        if let i = sources.firstIndex(where: { $0.id == source.id }) {
            sources[i] = source
        } else {
            sources.append(source)
        }
        persist()
    }

    func password(for source: IPTVSource) -> String {
        Keychain.get(source.credentialKey)
    }

    func save(_ source: IPTVSource, password: String) {
        if var old = sources.first(where: { $0.id == source.id }) {
            let samePassword = self.password(for: old) == password
            old.name = source.name
            // Another address or sign-in is another catalogue: the copies here
            // are of the old one.
            if old != source || !samePassword { forgetLists(of: source) }
        }
        if open?.id == source.id { open = source }
        Keychain.set(password, for: source.credentialKey)
        save(source)
    }

    /// Saves a new playlist once it has been seen to work, and otherwise says
    /// what is wrong with it. What came back is kept, for opening it.
    func add(_ source: IPTVSource, password: String) async -> String? {
        do {
            let listing = try await Self.fetch(source, password: password)
            // Nobody is waiting for it any more.
            guard !Task.isCancelled else { return nil }
            save(source, password: password)
            ServerRefresh.stampIfFirst(source.id)
            Self.writeCache(source, text: listing.text)
            return nil
        } catch {
            return Self.words(for: error)
        }
    }

    private func forgetLists(of source: IPTVSource) {
        for section in Section.allCases {
            try? FileManager.default.removeItem(at: Self.cacheURL(source, section: section))
        }
        guard open?.id == source.id else { return }
        channels = []
        movies = []
        series = []
        fetchedAt = nil
        account = nil
    }

    func remove(_ source: IPTVSource) {
        sources.removeAll { $0.id == source.id }
        for section in Section.allCases {
            try? FileManager.default.removeItem(at: Self.cacheURL(source, section: section))
        }
        Keychain.remove(source.credentialKey)
        // Otherwise re-adding the same provider inherits the wall the old
        // entry had earned.
        ServerRefresh.forget(source.id)
        if open?.id == source.id { close() }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    // MARK: channels

    /// A refresh the user asked for, which is the only kind that moves the
    /// clock.
    ///
    /// Stamped *before* the load rather than after, so a provider that is
    /// briefly down does not leave somebody walled with an ad already watched.
    /// The ad was paid for the attempt; charging again for the retry would be
    /// the one version of this nobody could defend.
    func refresh() async {
        guard let source = open else { return }
        ServerRefresh.stamp(source.id)
        expired = false
        await load(source, force: true)
    }

    func close() {
        open = nil
        channels = []
        movies = []
        series = []
        section = .live
        failure = nil
        fetchedAt = nil
        expired = false
        account = nil
    }

    /// Films or series, fetched the first time somebody asks to see them.
    ///
    /// A panel's film catalogue is routinely larger than its channel list, so
    /// pulling both on sign-in would make every launch pay for something most
    /// sessions never open. Cached under their own names, on the same three
    /// hours as the channels.
    func loadSection(_ wanted: Section) async {
        section = wanted
        guard let source = open, source.kind.usesXtream else { return }
        switch wanted {
        case .live:
            return
        case .movies where !movies.isEmpty:
            return
        case .series where !series.isEmpty:
            return
        default:
            break
        }

        failure = nil
        if wanted == .movies, let cached = Self.readCache(source, section: .movies) {
            movies = StreamModel.parse(cached.text, base: cached.base)
            if Date().timeIntervalSince(cached.at) < Self.freshness { return }
            // Old but usable: shown while the new list comes.
        }

        isLoading = true
        defer { isLoading = false }

        let password = password(for: source)
        do {
            if wanted == .movies {
                let found = try await XtreamClient.movies(
                    host: source.host, username: source.username, password: password
                )
                Self.writeCache(source, section: .movies, text: XtreamClient.m3u(found))
                // Closed meanwhile, or another one opened.
                if open?.id == source.id { movies = found }
            } else {
                let found = try await XtreamClient.series(
                    host: source.host, username: source.username, password: password
                )
                if open?.id == source.id { series = found }
            }
        } catch {
            guard open?.id == source.id, wanted == .movies ? movies.isEmpty : series.isEmpty else { return }
            failure = Self.words(for: error)
        }
    }

    /// The seasons of one series. Never cached — it is one small call, and a
    /// stale episode list is the kind of wrong nobody forgives.
    func episodes(of show: XtreamSeries) async -> [XtreamSeason] {
        guard let source = open, source.kind.usesXtream else { return [] }
        return (try? await XtreamClient.episodes(
            host: source.host,
            username: source.username,
            password: password(for: source),
            seriesID: show.id
        )) ?? []
    }

    /// Opens a playlist from cache when the cache is young enough, and from the
    /// network when it is not.
    func load(_ source: IPTVSource, force: Bool = false) async {
        open = source
        failure = nil

        // No expiry wall any more (docs/ads.md §5): the rewarded refresh wall
        // was replaced by an interstitial after the listing loads.
        expired = false

        if !force, let cached = Self.readCache(source) {
            channels = StreamModel.parse(cached.text, base: cached.base)
            fetchedAt = cached.at
            if !isStale { return }
            // Stale but usable: show it immediately and refresh underneath.
            // A channel list that is three hours old is still a channel list,
            // and staring at a spinner is worse than watching last night's.
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let listing = try await Self.fetch(source, password: password(for: source))
            // Starts the 24-hour clock on the first successful load and never
            // touches it again — see `ServerRefresh.stampIfFirst`, and note that
            // this method refreshes on its own every three hours.
            ServerRefresh.stampIfFirst(source.id)
            Self.writeCache(source, text: listing.text)
            // Closed meanwhile, or another one opened.
            guard open?.id == source.id else { return }
            channels = listing.channels
            account = listing.account
            fetchedAt = Date()
        } catch {
            // Only when there is nothing on screen. A refresh that fails over a
            // list already showing should leave the list alone.
            if open?.id == source.id, channels.isEmpty { failure = Self.words(for: error) }
        }
    }

    /// What a server gave: its channels, and the same as text to keep.
    private struct Listing {
        let channels: [M3UChannel]
        let account: XtreamClient.Account?
        let text: String
    }

    private struct Unusable: LocalizedError {
        let errorDescription: String?
    }

    /// The channels, by either way in.
    ///
    /// A panel's answer is kept as an M3U so both kinds of account share one
    /// cache format and one way back out of it — and so the cache is a file
    /// somebody can open and read if a channel ever goes missing.
    private static func fetch(_ source: IPTVSource, password: String) async throws -> Listing {
        if source.kind.usesXtream {
            let result = try await XtreamClient.load(
                host: source.host, username: source.username, password: password
            )
            return Listing(
                channels: result.channels, account: result.account, text: XtreamClient.m3u(result.channels)
            )
        }
        guard let url = source.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw Unusable(errorDescription: "That address is not valid. It should start with http:// or https://")
        }
        var request = URLRequest(url: url)
        // Generous: these files are large and the servers behind them are not
        // always quick.
        request.timeoutInterval = 30
        let data: Data
        do {
            data = try await XtreamClient.body(of: request)
        } catch XtreamClient.Failure.refused {
            // The subscription, not the address.
            throw Unusable(errorDescription: "The provider refused that playlist. The account may have expired.")
        }
        let text = String(decoding: data, as: UTF8.self)
        let channels = StreamModel.parse(text, base: url)
        // Any line of text would do as an address, a web page's too. Without a
        // single name in it, a list at least starts like one.
        let start = text.prefix(8).lowercased()
        guard !channels.isEmpty,
              text.contains("#EXTINF") || start.hasPrefix("#extm3u") || start.hasPrefix("http")
        else {
            throw Unusable(errorDescription: "That address answered, but there was no channel list in it.")
        }
        return Listing(channels: channels, account: nil, text: text)
    }

    private static func words(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Could not load that list."
    }

    // MARK: cache

    private struct Cached {
        let text: String
        let base: URL
        let at: Date
    }

    private static func cacheURL(_ source: IPTVSource, section: Section = .live) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let suffix = section == .live ? "" : "-" + section.rawValue
        return caches.appendingPathComponent("iptv-\(source.id.uuidString)\(suffix).m3u")
    }

    private static func readCache(_ source: IPTVSource, section: Section = .live) -> Cached? {
        let file = cacheURL(source, section: section)
        // An Xtream cache holds absolute URLs, so the base is only ever used by
        // the M3U kind — where a relative entry is still legal.
        let base = source.kind.usesXtream
            ? URL(string: XtreamClient.normalised(source.host) ?? "")
            : source.url
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let base
        else { return nil }
        // The file's own modification date is the timestamp — no second record
        // to write, and none to fall out of step with the file it describes.
        let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate])
            as? Date
        return Cached(text: text, base: base, at: at ?? .distantPast)
    }

    static func writeCache(
        _ source: IPTVSource, section: Section = .live, text: String
    ) {
        try? text.write(to: cacheURL(source, section: section), atomically: true, encoding: .utf8)
    }
}
