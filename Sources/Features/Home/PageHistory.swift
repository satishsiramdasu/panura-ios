import Foundation

/// Which pages history keeps, and under what name. Android's `PageHistory.kt`.
enum PageHistory {
    /// Says how somebody came to a page, not which page it is.
    private static let tracking: Set<Substring> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "igshid", "mc_cid", "mc_eid", "srsltid", "_gl",
    ]

    /// YouTube adds its own as a video opens (`ra`, `pp`, `si`, …). These are the
    /// ones that name something.
    private static let youTubeNames: Set<Substring> = ["v", "list", "search_query"]

    /// The same for every address of one page: with `www.` or on the phone site,
    /// with a slash at the end, at a heading, or with tracking added.
    static func key(_ url: String) -> String {
        let address = url.range(of: "://").map { url[$0.upperBound...] } ?? url[...]
        let parts = address.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let page = parts[0].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var place = page[0]
        while place.hasSuffix("/") { place.removeLast() }
        let slash = place.firstIndex(of: "/") ?? place.endIndex
        let host = MostVisited.site(MostVisited.bare(place[..<slash].lowercased()))
        let query = (page.count > 1 ? page[1] : "").split(separator: "&").filter { pair in
            let name = pair.prefix { $0 != "=" }
            return host == "youtube.com" ? youTubeNames.contains(name) : !tracking.contains(name) && !name.hasPrefix("utm_")
        }
        // A site drawn by script can keep its pages behind the #.
        let fragment = parts.count > 1 ? parts[1] : ""
        let route = fragment.hasPrefix("/") || fragment.hasPrefix("!") ? String(fragment) : ""
        return [host, String(place[slash...]), query.joined(separator: "&"), route].joined(separator: "\n")
    }

    /// One row per page, newest first, under any name one of its rows has. A row
    /// with no name and another page at its heels is an address that only sent
    /// people on: earlier versions kept those.
    static func rows(_ saved: [SiteEntry]) -> [SiteEntry] {
        var pages: [SiteEntry] = []
        var places: [String: Int] = [:]
        for entry in saved.sorted(by: { $0.lastVisit > $1.lastVisit }) {
            guard let i = places[key(entry.url)] else {
                places[key(entry.url)] = pages.count
                pages.append(entry)
                continue
            }
            pages[i].visits += entry.visits
            if !isNamed(pages[i]) { pages[i].title = entry.title }
            guard pages[i].poster == nil else { continue }
            pages[i].poster = entry.poster
            pages[i].posterAlt = entry.posterAlt
        }
        return pages.enumerated().filter { i, page in
            isNamed(page) || i == 0 || pages[i - 1].lastVisit.timeIntervalSince(page.lastVisit) > 10
        }.map(\.element)
    }

    /// A page that never gave its name goes by its site's.
    private static func isNamed(_ page: SiteEntry) -> Bool {
        !page.title.isEmpty && MostVisited.bare(page.title) != page.host
    }
}

struct OpenPage: Equatable {
    var url: URL
    var title: String
}

/// Sees which page is open and what it is called, and has it written down.
///
/// Address and name are read together, a moment after either changes. By then an
/// address that only sends people on is gone, and a site that swaps its pages in
/// place has named the new one.
@MainActor
final class PageLog {
    typealias Later = (_ seconds: Double, _ then: @escaping @MainActor () -> Void) -> Void

    private let later: Later
    private let open: @MainActor () -> OpenPage?
    private let write: @MainActor (OpenPage) -> Void
    private var last: OpenPage?
    private var looking = false

    init(
        later: @escaping Later = PageLog.wait,
        open: @escaping @MainActor () -> OpenPage?, write: @escaping @MainActor (OpenPage) -> Void
    ) {
        self.later = later
        self.open = open
        self.write = write
    }

    nonisolated static func wait(_ seconds: Double, _ then: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            then()
        }
    }

    /// The page may have changed.
    func stirred() {
        guard !looking else { return }
        looking = true
        later(0.5) { [weak self] in
            self?.looking = false
            self?.look()
        }
    }

    /// A page has loaded, not been swapped in place: the last one leaves it nothing.
    func loaded() {
        last = nil
        stirred()
    }

    private func look() {
        guard let page = open(), page != last else { return }
        // Swapped in place, a page goes by the last one's name until it has its own.
        let inherited = last.map {
            !page.title.isEmpty && $0.title == page.title
                && PageHistory.key($0.url.absoluteString) != PageHistory.key(page.url.absoluteString)
        } ?? false
        last = page
        // With no name it may only be sending people on. One that stays is a page.
        let nameless = page.title.isEmpty
        if !nameless { write(OpenPage(url: page.url, title: inherited ? "" : page.title)) }
        guard inherited || nameless else { return }
        later(2) { [weak self] in
            if let self, self.open() == page { self.write(page) }
        }
    }
}
