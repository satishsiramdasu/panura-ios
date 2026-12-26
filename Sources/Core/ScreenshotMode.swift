#if DEBUG
import Foundation
import Photos
import UIKit

/// Fills the app with enough state to photograph, for the App Store screenshot
/// run in `Tests/Screenshots/StoreScreenshots.swift`.
///
/// DEBUG only, and gated on a launch argument the test passes — the screenshot
/// build is a Debug one, and nothing here can exist in a release binary. Every
/// release path (`ios-release.yml`) archives Release, so this file is not
/// compiled into anything that reaches App Store Connect.
///
/// **Why seed at all.** The screenshots that sell this app are the ones showing
/// a stream detected on a real page — and driving that off the live web on a CI
/// runner means a third-party site, its ads and its consent dialog deciding
/// whether the run produces a usable image. The UI in these shots is the real
/// UI, rendering real models; only the page and the streams behind the bar are
/// fixtures.
enum ScreenshotMode {
    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-panura-screenshots")
    }

    /// Which screen this launch is for, from `-panura-screen <name>`.
    ///
    /// The run takes one screenshot per launch and never taps anything, which is
    /// not fussiness — it is the only thing that works here. XCUITest waits for
    /// the app to be idle before every interaction, and this app is never idle
    /// where the screenshots are: a page with CSS animation, a video playing, a
    /// timer refreshing fixtures. Every `tap()` then waits out its full
    /// quiescence timeout, which is how a 16-minute run became a 25-minute
    /// timeout twice. A screenshot needs no idle app; a tap does.
    static var screen: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "-panura-screen"), i + 1 < arguments.count else {
            return "home"
        }
        return arguments[i + 1]
    }

    /// The App Store's own pictures, as opposed to those for checking a page: the
    /// lists hold films with covers, and there is a phone library and a TV.
    static var isListing: Bool {
        ProcessInfo.processInfo.arguments.contains("-panura-listing")
    }

    /// A cover that only the listing run puts into the app (Tests/Screenshots/covers).
    private static func coverURL(_ name: String) -> URL? {
        Bundle.main.url(forResource: "cover-" + name, withExtension: "jpg")
    }

    private static func cover(_ name: String) -> String? { coverURL(name)?.absoluteString }

    /// What the photo library holds, on a simulator that has none.
    @MainActor
    static let library: [LocalVideoAsset] = [
        ("Mountain Walk.mp4", "mountain", 768), ("Harbour Lights.mp4", "harbour", 317),
        ("Coastline Drive.mp4", "coast", 512), ("Northern Lights.mp4", "aurora", 866),
        ("Desert Dunes.mp4", "desert", 1_264), ("Lake at Dawn.mp4", "lake", 581),
        ("Road at Sunset.mp4", "road", 372), ("Big Buck Bunny.mp4", "bunny", 596),
        ("Butterfly.mov", "butterfly", 48), ("Under the Tree.mov", "burrow", 74),
        ("Three Friends.mov", "rodents", 131), ("Evening Harbour.mp4", "harbour", 243),
    ].enumerated().map { index, video in
        let asset = SampleVideo()
        asset.seconds = Double(video.2)
        asset.made = ago(hours: 5 + index * 31)
        return LocalVideoAsset(
            id: video.0, title: video.0, asset: asset,
            thumbnail: coverURL(video.1).flatMap { UIImage(contentsOfFile: $0.path) }
        )
    }

    /// What is in front for this launch.
    static var section: AppDestination {
        switch screen {
        case "web", "found", "options": return .web
        case "videos": return .videos
        default: return .home
        }
    }

    /// The page over it, for the shots that are only for looking at.
    static var place: Shell.Place? {
        switch screen {
        case "links", "links-playlist": return .links
        case "saved": return .saved
        case "library": return .library(isListing ? .watching : .history)
        case "settings": return .settings(nil)
        case "settings-browser": return .settings(.browser)
        case "settings-subtitles": return .settings(.subtitles)
        case "settings-about": return .settings(.about)
        case "settings-news": return .settings(.whatsNew)
        case "later": return .library(.later)
        case "help": return .help
        case "report": return .report
        case "clear": return .clearData
        default: return nil
        }
    }

    /// Pop-ups and layers that are nobody's place.
    @MainActor
    static func openOverlay() async {
        // Once the page under it is there to be drawn behind it.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        switch screen {
        case "cast": CastPicker.shared.open()
        case "address": BrowserChrome.shared.homeAddressRequest += 1
        case "playlist", "playlist-groups", "playlist-films":
            // Kept as if it had just been fetched, so that nothing is asked for.
            IPTVStore.shared.save(playlist)
            IPTVStore.writeCache(playlist, text: channels)
            IPTVStore.writeCache(playlist, section: .movies, text: films)
            HomeView.open(playlist)
            if screen == "playlist-films" {
                // Its films can only be asked for once it is open.
                await IPTVStore.shared.load(playlist)
                await IPTVStore.shared.loadSection(.movies)
            }
        case "remote":
            CastFlow.shared.showSample(CastQueueItem(
                id: "sample", title: "Big Buck Bunny",
                payload: .stream(MediaItem(title: "Big Buck Bunny", url: URL(string: page)!, isLocal: false)),
                posterURL: coverURL("bunny")
            ))
            PanuraCastManager.shared.showSample(title: "Big Buck Bunny", tv: "Living Room TV")
            CastPicker.shared.openControls()
        case "options":
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            BrowserChrome.shared.openOptions()
        default: break
        }
    }

    private static let playlist: IPTVSource = {
        var source = IPTVSource()
        source.id = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000001")!
        source.name = "Community TV"
        source.host = "http://example.com"
        source.username = "demo"
        return source
    }()

    /// Made-up channels, in groups of every size.
    static let channels = list(["News": 14, "Sports": 11, "Films, all day": 9, "Kids": 8, "Music": 6, "Travel": 3])
    private static let films = list(["Drama": 12, "Comedy": 9, "Documentary": 7, "Animation": 4])

    private static func list(_ groups: KeyValuePairs<String, Int>) -> String {
        groups.reduce(into: "#EXTM3U\n") { text, group in
            for n in 1...group.value {
                text += "#EXTINF:-1 group-title=\"\(group.key)\",\(group.key) \(n)\n"
                    + "http://example.com/\(text.utf8.count).ts\n"
            }
        }
    }

    /// The player opens by itself on this launch, over the bundled clip.
    static var wantsPlayer: Bool { isActive && screen.hasPrefix("player") }

    /// Player shots that are for checking the controls rather than for the
    /// store: "player-portrait", "player-landscape-subtitles". The last word may
    /// name a panel, which is then open from the start.
    private static var playerOptions: [String] {
        guard wantsPlayer else { return [] }
        return screen.split(separator: "-").dropFirst().map(String.init)
    }

    static var playerPanel: PlayerPanelKind? {
        playerOptions.last.flatMap(PlayerPanelKind.init(rawValue:))
    }

    /// Switched on, with a preset chosen.
    static func equalizer(from current: PlayerEqualizer) -> PlayerEqualizer {
        var on = current
        on.enabled = true
        if let movie = PlayerEqualizer.presets.first(where: { $0.name == "Movie" }) { on.gains = movie.gains }
        return on
    }

    /// A menu of the bottom bar, open from the start. Only those with a name no
    /// card has: "speed", "quality".
    static var playerMenu: QuickMenuKind? {
        playerPanel == nil ? playerOptions.last.flatMap(QuickMenuKind.init(rawValue:)) : nil
    }

    /// Keeps the player upright, where a wide clip would otherwise turn it.
    static var holdsPortrait: Bool { playerOptions.contains("portrait") }

    /// Three times the one clip, so the playlist button has a list to open. Not
    /// on the store's own shot, which is of a single video.
    static var demoPlaylist: PlayerPlaylist? {
        guard !playerOptions.isEmpty, let item = demoItem else { return nil }
        let titles = ["Coastline drive", "Rooftop timelapse", "Harbour at night"]
        return PlayerPlaylist(count: titles.count, startIndex: 0) { _ in
            item
        } row: { i in
            PlayerPlaylist.Row(title: titles[i], duration: "0:14")
        }
    }

    /// The clip the player shot is taken over, bundled by the post-build script
    /// in project.yml. Nil in any build the screenshot workflow did not render
    /// it for, which is every build but that one.
    static var demoItem: MediaItem? {
        guard let url = Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4") else {
            return nil
        }
        guard isListing else { return MediaItem(title: "Coastline drive", url: url, isLocal: true) }
        // Somewhere in the middle of it, as if it were being watched.
        UserDefaults.standard.set(195.0, forKey: ResumePosition.key(url.absoluteString))
        return MediaItem(title: "Big Buck Bunny", url: url, isLocal: true)
    }

    /// The page the browser shot is taken on: our own, so no other company's
    /// branding ends up in a screenshot on the App Store.
    ///
    /// A purpose-built video page, not `/support` as before. The support page is
    /// clean but it is a support page — a found-stream bar floating over a FAQ
    /// shows the feature working on nothing, and the first screenshot is the one
    /// place detection gets sold. `/demo` is laid out like an ordinary video page
    /// and carries two real renditions for the bar to have found.
    ///
    /// Not the site root, and never the site root: it carries a Google Play
    /// badge, and App Review guideline 2.3.10 rejects metadata naming or showing
    /// another mobile platform — screenshots are metadata. `/demo` names no
    /// platform at all.
    static let page = oneVideo ? "https://panura.app/terms" : "https://panura.app/demo"
    /// A page with nothing of its own, and a single video found on it. For looking
    /// at, not for the store.
    static var oneVideo: Bool {
        ProcessInfo.processInfo.arguments.contains("-panura-one-video")
    }

    /// Written before `BrowsingStore.shared` is first touched — it loads its
    /// lists in `init`, so anything set afterwards would not be read until the
    /// next launch.
    static func seedDefaults() {
        guard isActive else { return }
        Task { @MainActor in TypingWatch.start() }
        let defaults = UserDefaults.standard
        // Each launch says what Home it is of; the simulator keeps the last one.
        defaults.set(screen == "newcomer" || screen == "welcome", forKey: "home_newcomer")
        defaults.set(ProcessInfo.processInfo.arguments.contains("-panura-flat"), forKey: "look.flat")
        // The playlist pages add their own; no other page is to show it.
        defaults.removeObject(forKey: "iptv_sources")
        seedSaved()
        if screen == "welcome" { defaults.set(false, forKey: "welcome_read") }
        guard screen != "newcomer", screen != "welcome" else {
            ["home_host_visits", "home_bookmarks", "home_resume", "home_history", "home_watch_later", "home_watched"]
                .forEach(defaults.removeObject)
            return
        }

        if isListing { return seedListing() }

        // A fresh simulator has no history, and Home without its grids is a
        // screenshot of an empty screen. These are ordinary, legitimate video
        // sites — nothing that reads as a piracy directory in a store listing.
        let visits: [HostVisit] = [
            HostVisit(host: "archive.org", label: "Internet Archive", visits: 14, lastVisit: ago(hours: 2)),
            HostVisit(host: "vimeo.com", label: "Vimeo", visits: 9, lastVisit: ago(hours: 6)),
            HostVisit(host: "wikipedia.org", label: "Wikipedia", visits: 7, lastVisit: ago(hours: 20)),
            HostVisit(host: "panura.app", label: "Panura", visits: 5, lastVisit: ago(hours: 26)),
        ]
        let bookmarks: [SiteEntry] = [
            SiteEntry(url: "https://archive.org/details/movies", title: "Internet Archive"),
            SiteEntry(url: "https://vimeo.com/watch", title: "Vimeo"),
            SiteEntry(url: "https://panura.app", title: "Panura"),
        ]
        // Deliberately unfinished and unbranded: this is the user's own
        // watch-in-progress, so the titles are the kind of thing a file is
        // actually called.
        let resumes: [ResumeEntry] = [
            ResumeEntry(
                url: "https://archive.org/download/demo/coastline-drive.mp4",
                title: "Coastline drive",
                position: 1_284, duration: 3_120, updated: ago(hours: 3)
            ),
            ResumeEntry(
                url: "file:///var/mobile/Media/rooftop-timelapse.mkv",
                title: "Rooftop timelapse",
                position: 96, duration: 540, isLocal: true, updated: ago(hours: 30)
            ),
        ]

        write(visits, "home_host_visits")
        write(bookmarks, "home_bookmarks")
        write(resumes, "home_resume")
        write([
            SiteEntry(url: "https://archive.org/details/mountain-walk", title: "Mountain walk"),
            SiteEntry(url: "https://archive.org/details/night-train", title: "Night train"),
        ], "home_watch_later")
        write([
            WatchedEntry(
                url: "https://archive.org/download/demo/harbour-lights.mp4", title: "Harbour lights",
                finished: ago(hours: 20)
            ),
        ], "home_watched")
        // Recents is per-page where the tally above is per-host; both grids are
        // on Home, and one of them being empty is as obvious as both.
        write(screen == "address" ? pages : bookmarks, "home_history")
    }

    /// One saved video, of the clip the player's pictures are taken over. It has no
    /// poster, so its card makes a picture of the file.
    private static func seedSaved() {
        let files = FileManager.default
        let list = DownloadStore.root.appendingPathComponent("downloads.json")
        try? files.removeItem(at: list)
        guard !isListing, screen != "newcomer", screen != "welcome",
              let clip = Bundle.main.url(forResource: "screenshot-demo", withExtension: "mp4")
        else { return }
        let file = "sample-night-drive.mp4"
        try? files.copyItem(at: clip, to: DownloadStore.root.appendingPathComponent(file))
        var entry = DownloadEntry(
            id: UUID(), title: "Night drive.mp4", pageURL: "https://archive.org/details/night-drive",
            streamURL: "https://archive.org/download/demo/night-drive.mp4", headers: [:],
            status: .complete, isHLS: false
        )
        entry.localPath = file
        entry.completedAt = ago(hours: 4)
        try? JSONEncoder().encode([entry]).write(to: list)
    }

    private static func seedListing() {
        write([
            HostVisit(host: "panura.app", label: "Panura", visits: 5, lastVisit: ago(hours: 2)),
            HostVisit(host: "archive.org", label: "Internet Archive", visits: 4, lastVisit: ago(hours: 6)),
        ], "home_host_visits")
        write([SiteEntry(url: "https://panura.app/demo", title: "Panura")], "home_bookmarks")
        write([SiteEntry(url: "https://panura.app/demo", title: "Big Buck Bunny")], "home_history")

        func resume(_ title: String, _ name: String, _ position: Double, _ duration: Double, _ hours: Int) -> ResumeEntry {
            var entry = ResumeEntry(
                url: "https://panura.app/demo/\(name).mp4", title: title,
                position: position, duration: duration, updated: ago(hours: hours)
            )
            entry.poster = cover(name)
            return entry
        }
        write([
            resume("Big Buck Bunny", "bunny", 195, 596, 1),
            resume("Northern Lights", "aurora", 610, 866, 9),
            resume("Coastline Drive", "coast", 122, 512, 30),
            resume("Desert Dunes", "desert", 880, 1_264, 52),
        ], "home_resume")

        func later(_ title: String, _ name: String) -> SiteEntry {
            var entry = SiteEntry(url: "https://panura.app/demo/#\(name)", title: title)
            entry.poster = cover(name)
            return entry
        }
        write([
            later("Mountain Walk", "mountain"), later("Lake at Dawn", "lake"), later("Road at Sunset", "road"),
        ], "home_watch_later")

        var watched = WatchedEntry(url: "https://panura.app/demo/harbour.mp4", title: "Harbour Lights")
        watched.finished = ago(hours: 20)
        watched.poster = cover("harbour")
        write([watched], "home_watched")
    }

    /// More of them than fit on the screen, to see how the list ends.
    private static let pages = (1...24).map { n in
        SiteEntry(url: "https://archive.org/details/film-\(n)", title: "Film \(n)")
    }

    /// The streams the found-bar reports on the browser shot.
    ///
    /// Two of them, of different qualities, because one is the case the bar was
    /// redesigned away from: the badge counts and the quality rows are what the
    /// screenshot is for.
    /// These are the real URLs the demo page carries, so the bar in the
    /// screenshot shows what a device actually finds on it. They stay a fixture
    /// rather than being left to detection because a CI runner's cold web view
    /// deciding whether the bar is populated is how a run produces an empty shot.
    static func demoVideos() -> [ExtractedVideo] {
        let base = "https://panura.app/demo"
        if isListing {
            // What the page itself offers, so that nothing is listed twice.
            return ["720p", "480p"].map { size in
                ExtractedVideo(
                    url: URL(string: "\(base)/big-buck-bunny-\(size).mp4")!, title: "Big Buck Bunny",
                    headers: [:], contentType: "mp4", source: .network
                )
            }
        }
        let both = [
            ExtractedVideo(
                url: URL(string: "\(base)/clip-1080.mp4")!,
                title: "Big Buck Bunny — open movie sample",
                headers: [:],
                contentType: "mp4",
                source: .network
            ),
            ExtractedVideo(
                url: URL(string: "\(base)/clip-720.mp4")!,
                title: "Big Buck Bunny — open movie sample",
                headers: [:],
                contentType: "mp4",
                source: .network
            ),
        ]
        return oneVideo ? [both[0]] : both
    }

    /// Loads the demo page and keeps the found-bar populated while the shot is
    /// taken.
    ///
    /// Re-applied on a timer rather than set once: `BrowserModel` clears
    /// `foundVideos` on every navigation, and a fixture set before the page
    /// commits would be wiped by the load it is meant to accompany. Ten seconds
    /// covers a cold web view on a CI runner and then stops.
    @MainActor
    static func prime(_ model: BrowserModel) {
        guard isActive else { return }

        let videos = demoVideos()
        let started = Date()
        // Both halves are retried, for the same reason: this runs from
        // BrowserView's `onAppear`, and `BrowserModel.load` is
        // `webView?.load(…)` — optional. At launch the web view may not exist
        // yet, and that load then silently does nothing, which is exactly how
        // the browser screenshot came out blank. Detections need the retry too,
        // because every navigation clears them.
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            Task { @MainActor in
                if Date().timeIntervalSince(started) > 20 {
                    timer.invalidate()
                    return
                }
                // Not "is the URL nil": retry until the page asked for is the one
                // showing.
                //
                // `isLoading` keeps the retry from restarting a load already in
                // flight: without it a slow page would be cancelled and
                // re-requested every second and never arrive.
                let onTarget = model.currentURL?.host?.contains("panura.app") ?? false
                if !onTarget, !model.isLoading { model.load(page) }
                if model.foundVideos.isEmpty { model.foundVideos = videos }
            }
        }
    }

    private static func ago(hours: Int) -> Date {
        Date().addingTimeInterval(-Double(hours) * 3_600)
    }

    private static func write<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// A video of the photo library that is nowhere: only what a list says of one.
final class SampleVideo: PHAsset, @unchecked Sendable {
    var seconds: Double = 0
    var made = Date()

    override var duration: TimeInterval { seconds }
    override var creationDate: Date? { made }
    override var pixelWidth: Int { 1920 }
    override var pixelHeight: Int { 1080 }
    override var mediaType: PHAssetMediaType { .video }
}
#endif
