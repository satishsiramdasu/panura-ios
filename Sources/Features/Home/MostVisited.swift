import Foundation

/// Which sites the Most visited list shows, out of the tally of hosts.
/// Android's `MostVisited.kt`.
enum MostVisited {
    private static let limit = 12

    /// What Panura's own page says when a site does not answer; see
    /// `WebViewContainer.Coordinator.describe`.
    private static let failedTitles: Set<String> = [
        "no internet connection", "the site took too long", "site not found", "can't reach this site",
        "connection isn't private", "couldn't open this page",
    ]

    private static let searchEngines: Set<String> = [
        "search.brave.com", "google.com", "google.co.in", "google.co.uk", "bing.com", "duckduckgo.com", "yahoo.com",
        "search.yahoo.com", "baidu.com", "yandex.com", "yandex.ru",
    ]

    /// Name endings that only mean something on somebody's own network.
    private static let localEndings = [".local", ".lan", ".home", ".internal", ".home.arpa"]

    static func isFailedTitle(_ title: String) -> Bool {
        failedTitles.contains(title.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// An address on this network, not a site. The tally keeps the host alone,
    /// so a tile for one would open https on the usual port, which is not where
    /// it was.
    static func isLocal(_ host: String) -> Bool {
        if !host.contains(".") || host.contains(":") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ (1...3).contains($0.count) && $0.allSatisfy(\.isNumber) }) { return true }
        return localEndings.contains(where: host.hasSuffix)
    }

    static func bare(_ host: String) -> String {
        host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// A site and its phone twin (`m.`) are one site.
    static func site(_ host: String) -> String {
        host.hasPrefix("m.") ? String(host.dropFirst(2)) : host
    }

    /// The sites opened most, best first; the later one first among equals.
    static func sites(_ visits: [HostVisit]) -> [HostVisit] {
        let real = visits.compactMap { visit -> HostVisit? in
            guard !isLocal(visit.host), !searchEngines.contains(visit.host) else { return nil }
            guard isFailedTitle(visit.label) else { return visit }
            // Down once is still a site; one that has never opened is not.
            guard visit.visits > 1 else { return nil }
            var named = visit
            named.label = visit.host
            return named
        }
        let ranked: (HostVisit, HostVisit) -> Bool = {
            $0.visits == $1.visits ? $0.lastVisit > $1.lastVisit : $0.visits > $1.visits
        }
        let merged = Dictionary(grouping: real) { site($0.host) }.values.compactMap { twins -> HostVisit? in
            guard var most = twins.min(by: ranked) else { return nil }
            most.visits = twins.reduce(0) { $0 + $1.visits }
            return most
        }
        return Array(merged.sorted(by: ranked).prefix(limit))
    }
}
