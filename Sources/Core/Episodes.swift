import Foundation

/// What a file or channel name says about the episode it holds.
///
/// Android's `EpisodeName`, pattern for pattern: the two apps read the same
/// playlists and folders, and must agree on what is a show.
struct EpisodeName: Equatable {
    /// "Caminandes"; empty when the name starts at the number ("S01E02 - Llamigos").
    var show: String
    var season: Int?
    var number: Int
    /// The episode's own name, or empty.
    var name: String

    private static let fileExtension = regex(#"\.(mkv|mp4|m4v|avi|mov|wmv|flv|webm|ts|m2ts|mpg|mpeg|3gp|ogv|m3u8)$"#)
    private static let releaseGroup = regex(#"^\s*[\[(][^\])]{1,40}[\])]\s*"#)
    private static let year = regex(#"[\s(\[]*\b(19|20)\d{2}\b[)\]]*\s*$"#)
    private static let spaces = regex(#"\s+"#)

    /// Everything from the first of these on describes the file, not the episode.
    private static let fileWords = regex(
        #"[\[(]|\b(\d{3,4}[pi]|4k|uhd|hdr10?|web[ -]?(dl|rip)?|blu[ -]?ray|b[dr]rip|dvd(rip)?|hdtv|x26[45]|h[ .]?26[45]|hevc|avc|aac|ac3|ddp?\d|10bit|proper|repack|multi)\b"#
    )

    /// Season then episode where a pattern has both; episode alone otherwise.
    private static let patterns: [NSRegularExpression] = [
        regex(#"\bS(\d{1,2})\s*[-.x]?\s*EP?\s?(\d{1,4})(?!\d)"#),
        regex(#"\bSeason\s?(\d{1,2})\W{0,4}(?:Episode|Ep)\.?\s?(\d{1,4})\b"#),
        regex(#"\b(\d{1,2})x(\d{2,3})\b"#, []),
        regex(#"\b(?:Episode|Ep)\.?\s?(\d{1,4})\b"#),
        regex(#"\bE(\d{2,4})\b"#, []),
        // "[Group] Show - 03 [1080p]". A year in that place is a film's.
        regex(#"\s-\s(?!(?:19|20)\d{2}\b)(\d{1,4})(?:v\d)?(?=\s*(?:$|[-\[(]))"#, []),
    ]

    init(show: String, season: Int?, number: Int, name: String) {
        self.show = show
        self.season = season
        self.number = number
        self.name = name
    }

    init?(_ raw: String) {
        var text = Self.remove(Self.fileExtension, from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        text = Self.remove(Self.releaseGroup, from: text).replacingOccurrences(of: "_", with: " ")
        // Dots stand for spaces only where the name has none of its own.
        if !text.trimmingCharacters(in: .whitespaces).contains(" ") {
            text = text.replacingOccurrences(of: ".", with: " ")
        }
        let whole = NSRange(text.startIndex..., in: text)
        guard let hit = Self.patterns.lazy.compactMap({ $0.firstMatch(in: text, range: whole) }).first,
              let place = Range(hit.range, in: text)
        else { return nil }
        let numbers = (1..<hit.numberOfRanges).compactMap { group in
            Range(hit.range(at: group), in: text).flatMap { Int(text[$0]) }
        }
        guard let number = numbers.last else { return nil }
        var after = String(text[place.upperBound...])
        if let words = Self.fileWords.firstMatch(in: after, range: NSRange(after.startIndex..., in: after)),
           let start = Range(words.range, in: after)?.lowerBound {
            after = String(after[..<start])
        }
        self.init(
            show: Self.tidy(String(text[..<place.lowerBound])),
            season: numbers.count > 1 ? numbers.first : nil,
            number: number,
            name: Self.tidy(after)
        )
    }

    /// The same show however it was typed: case, dots and a year make no difference.
    static func sameShow(_ show: String) -> String {
        String(remove(year, from: show).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }).lowercased()
    }

    private static func tidy(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " -.,:|\u{00b7}\u{2013}\u{2014}_"))
        return spaces.stringByReplacingMatches(
            in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed), withTemplate: " "
        )
    }

    private static func remove(_ pattern: NSRegularExpression, from text: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static func regex(
        _ pattern: String, _ options: NSRegularExpression.Options = .caseInsensitive
    ) -> NSRegularExpression {
        // Constants, every one of them read by a test.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: options)
    }
}

/// One episode a player can go on to.
struct ShowEpisode: Codable, Hashable {
    var url: String
    /// The whole title, show included: what the player and Continue Watching show.
    var title: String
    /// The episode's own name, or empty.
    var name: String = ""
    var season: Int?
    var number: Int?
    var art: String?
    var seconds: Int?

    /// "Season 1, episode 3".
    var place: String {
        guard let number else { return "" }
        guard let season else { return "Episode \(number)" }
        return "Season \(season), episode \(number)"
    }
}

/// A show's episodes in the order they are watched.
struct ShowQueue: Codable, Hashable {
    /// Tells one show from another across sources; never shown.
    var key: String
    var name: String
    var episodes: [ShowEpisode]

    func index(of url: String) -> Int? { episodes.firstIndex { $0.url == url } }

    func after(_ url: String) -> ShowEpisode? {
        guard let index = index(of: url), index + 1 < episodes.count else { return nil }
        return episodes[index + 1]
    }
}

enum Episodes {
    /// "Caminandes · S1 E3 · Llamigos".
    static func title(show: String, season: Int?, number: Int?, name: String) -> String {
        var place = ""
        if let number { place = (season.map { "S\($0) " } ?? "") + "E\(number)" }
        return [show, place, name].filter { !$0.isEmpty }.joined(separator: " \u{00b7} ")
    }

    /// The show `picked` belongs to, out of `items`: its episodes in order, or
    /// nil when the names do not say there is more than one. A folder of films
    /// is not a show, so nothing here goes by position alone.
    ///
    /// `place` tells apart shows of the same name (a folder, a playlist) and
    /// `fallback` names a show whose files start at the number.
    static func queue<T>(
        _ items: [T], picked: T, place: String, fallback: String,
        url: (T) -> String, title: (T) -> String, art: (T) -> String? = { _ in nil }
    ) -> ShowQueue? {
        guard let mine = EpisodeName(title(picked)) else { return nil }
        let show = EpisodeName.sameShow(mine.show)
        // Reading a name costs a few patterns, and a playlist runs to tens of
        // thousands, so most are turned away on their first letters.
        let start = show.prefix(3).map { String($0) }
        let pickedURL = url(picked)
        var copies: [Int: (item: T, name: EpisodeName)] = [:]
        for item in items {
            let text = title(item)
            if start.contains(where: { text.range(of: $0, options: .caseInsensitive) == nil }) { continue }
            guard let name = EpisodeName(text), EpisodeName.sameShow(name.show) == show else { continue }
            // The same episode twice (a 4K copy): the one that was picked, or the first.
            let slot = (name.season ?? 1) * 100_000 + name.number
            if copies[slot] == nil || url(item) == pickedURL { copies[slot] = (item, name) }
        }
        guard copies.count > 1 else { return nil }
        let name = mine.show.isEmpty ? fallback : mine.show
        return ShowQueue(
            key: "\(place)|\(show)",
            name: name,
            episodes: copies.sorted { $0.key < $1.key }.map { _, copy in
                ShowEpisode(
                    url: url(copy.item),
                    title: Self.title(show: name, season: copy.name.season, number: copy.name.number, name: copy.name.name),
                    name: copy.name.name,
                    season: copy.name.season,
                    number: copy.name.number,
                    art: art(copy.item).flatMap { $0.isEmpty ? nil : $0 }
                )
            }
        )
    }

    /// What tells which Continue Watching card a video belongs on: its show's
    /// name as the title gives it, so that what was watched before shows were
    /// kept, or from another source, joins the same one. `show` (a queue's key)
    /// where the title does not say; nil for anything that is not an episode.
    static func card(show: String?, title: String) -> String? {
        if let name = EpisodeName(title) {
            let same = EpisodeName.sameShow(name.show)
            if !same.isEmpty { return same }
        }
        return show
    }

    /// One card per show: of the episodes on a card, only the one watched last
    /// stays, and none at all once that one is finished. Everything else passes
    /// through untouched, in the order it came.
    static func onePerShow<T>(
        _ items: [T], card: (T) -> String?, playedAt: (T) -> Date, finished: (T) -> Bool
    ) -> [T] {
        let cards = items.map(card)
        var latest: [String: Int] = [:]
        for (index, key) in cards.enumerated() {
            guard let key else { continue }
            if let held = latest[key], playedAt(items[held]) >= playedAt(items[index]) { continue }
            latest[key] = index
        }
        return items.indices.filter { index in
            !finished(items[index]) && (cards[index] == nil || latest[cards[index] ?? ""] == index)
        }.map { items[$0] }
    }
}
