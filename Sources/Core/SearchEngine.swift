import Foundation

/// Where words typed in the address bar are looked up, and who completes them while
/// they are being typed. Only engines that do both. Android's `SearchEngine.kt`.
enum SearchEngine: String, CaseIterable {
    case brave, google, duckduckgo, bing

    static let key = "search_engine"

    static var current: SearchEngine {
        UserDefaults.standard.string(forKey: key).flatMap(SearchEngine.init(rawValue:)) ?? .brave
    }

    var label: String {
        switch self {
        case .brave: return "Brave"
        case .google: return "Google"
        case .duckduckgo: return "DuckDuckGo"
        case .bing: return "Bing"
        }
    }

    private var host: String {
        switch self {
        case .brave: return "search.brave.com"
        case .google: return "www.google.com"
        case .duckduckgo: return "duckduckgo.com"
        case .bing: return "www.bing.com"
        }
    }

    /// What the browser opens on when it has no page of its own.
    var home: URL { URL(string: "https://\(host)/")! }

    func results(for words: String) -> URL {
        let path = self == .duckduckgo ? "/" : "/search"
        return URL(string: "https://\(host)\(path)?q=\(Self.encoded(words))")!
    }

    /// Answers `["words", ["completion", …], …]`, whichever engine it is.
    func completions(for words: String) -> URL {
        let asked: String
        switch self {
        case .brave: asked = "https://search.brave.com/api/suggest?q="
        case .google: asked = "https://suggestqueries.google.com/complete/search?client=firefox&q="
        case .duckduckgo: asked = "https://duckduckgo.com/ac/?type=list&q="
        case .bing: asked = "https://www.bing.com/osjson.aspx?query="
        }
        return URL(string: asked + Self.encoded(words))!
    }

    /// `urlQueryAllowed` leaves "&" and "+" alone, and either changes the words;
    /// `alphanumerics` leaves every alphabet alone, and an address takes only one.
    private static func encoded(_ words: String) -> String {
        words.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Whether a page is an engine's own. Google sends people on to their own
    /// country's.
    private static func owns(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let bare = MostVisited.bare(host)
        return bare.hasPrefix("google.") || allCases.contains { MostVisited.bare($0.host) == bare }
    }

    private static func query(_ url: URL) -> String? {
        // Spaces come as pluses too.
        let words = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .percentEncodedQueryItems?.first { $0.name == "q" }?.value?
            .replacingOccurrences(of: "+", with: " ")
            .removingPercentEncoding?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return words?.isEmpty == false ? words : nil
    }

    /// An engine's front page, under any of the addresses it gives itself. Any
    /// engine's: the one in use may have changed since it was opened.
    static func isFrontPage(_ url: URL) -> Bool {
        owns(url) && ["", "/", "/webhp"].contains(url.path) && query(url) == nil
    }

    /// The words a page of results is for, or nil for any other page.
    static func words(of url: URL) -> String? {
        guard owns(url), ["", "/", "/search"].contains(url.path) else { return nil }
        return query(url)
    }
}
