import Foundation

/// Where the app learns a show's order: a panel's series, a playlist's loose
/// episodes, a server's folder. Android's `Shows.kt`.
enum Shows {
    /// The panel lists the seasons itself, so nothing is read off names but the
    /// episode's own.
    static func queue(_ series: XtreamSeries, seasons: [XtreamSeason], source: String) -> ShowQueue {
        ShowQueue(
            key: "iptv:\(source):\(series.id)",
            name: series.name,
            episodes: seasons.sorted { $0.number < $1.number }.flatMap { season in
                season.episodes.map { episode in
                    let own = ownName(episode, of: series)
                    return ShowEpisode(
                        url: episode.url.absoluteString,
                        title: Episodes.title(
                            show: series.name, season: season.number, number: episode.number, name: own
                        ),
                        name: own,
                        season: season.number,
                        number: episode.number,
                        art: (episode.still ?? series.cover)?.absoluteString,
                        seconds: episode.seconds
                    )
                }
            }
        )
    }

    /// Panels write "Show - S01E03 - Name", "Episode 3" or just the name.
    private static func ownName(_ episode: XtreamEpisode, of series: XtreamSeries) -> String {
        if let read = EpisodeName(episode.title) { return read.name }
        return episode.title.caseInsensitiveCompare(series.name) == .orderedSame ? "" : episode.title
    }

    /// An M3U playlist has no series, only names; those of one show sit
    /// anywhere in it.
    static func queue(channel picked: M3UChannel, in listed: [M3UChannel], source: String) -> ShowQueue? {
        guard let name = EpisodeName(picked.name) else { return nil }
        // "S01E02" on its own could be any show's; its group is all there is to go by.
        let nameless = name.show.isEmpty
        return Episodes.queue(
            nameless ? listed.filter { $0.group == picked.group } : listed,
            picked: picked,
            place: "iptv:\(source)" + (nameless ? ":\(picked.group ?? "")" : ""),
            fallback: picked.group ?? "",
            url: { $0.url.absoluteString },
            title: { $0.name },
            art: { $0.logo?.absoluteString }
        )
    }

    @MainActor
    static func queue(file picked: NetworkBrowser.Entry, in browser: NetworkBrowser) -> ShowQueue? {
        Episodes.queue(
            browser.entries.filter { !$0.isDirectory },
            picked: picked,
            place: "server:" + browser.levels.map(\.name).joined(separator: "/"),
            fallback: browser.levels.last?.name ?? "",
            url: { $0.url.absoluteString },
            title: { $0.name }
        )
    }
}

extension PlayerPlaylist {
    /// A show, in the order it is watched, standing on `item`. Nil when that is
    /// not one of its episodes.
    init?(show: ShowQueue, playing item: MediaItem) {
        guard let start = show.index(of: item.url.absoluteString) else { return nil }
        let episodes = show.episodes
        self.init(count: episodes.count, startIndex: start) { i in
            guard episodes.indices.contains(i), let url = URL(string: episodes[i].url) else { return nil }
            var next = MediaItem(
                title: episodes[i].title,
                url: url,
                isLocal: item.isLocal,
                thumbnailURL: episodes[i].art.flatMap(URL.init(string:)),
                headers: item.headers,
                castHeaders: item.castHeaders,
                origin: item.origin
            )
            next.isPrivate = item.isPrivate
            return next
        } row: { i in
            guard episodes.indices.contains(i) else { return Row(title: "") }
            let episode = episodes[i]
            return Row(
                title: Episodes.title(
                    show: "", season: episode.season, number: episode.number, name: episode.name
                ),
                duration: episode.seconds.map { PlayerClock.format(Double($0)) },
                imageURL: episode.art.flatMap(URL.init(string:))
            )
        }
        self.show = show
    }
}
