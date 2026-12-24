import Foundation

/// A page of Settings.
enum SettingsScreen: Hashable {
    case root, browser, playback, subtitles, gestures, localVideos, help, support, about, whatsNew

    /// What the header says while it is open.
    var title: String {
        switch self {
        case .root: return "Settings"
        case .browser: return "Web Browser"
        case .playback: return "Playback"
        case .subtitles: return "Subtitles"
        case .gestures: return "Gestures"
        case .localVideos: return "Storage settings"
        case .help: return "Help"
        case .support: return "Support"
        case .about: return "About"
        case .whatsNew: return "What's New"
        }
    }

    var icon: String {
        switch self {
        case .root: return "gearshape"
        case .browser: return "globe"
        case .playback: return "play.circle"
        case .subtitles: return "captions.bubble"
        case .gestures: return "hand.draw"
        case .localVideos: return "folder"
        case .help: return "questionmark.circle"
        case .support: return "ladybug"
        case .about: return "info.circle"
        case .whatsNew: return "sparkles"
        }
    }
}

/// Something a search in Settings can find: a page, a setting on one, or a
/// question in Help.
struct SettingsHit: Identifiable, Equatable {
    let title: String
    /// The page it is on. Nil for a page itself.
    var page: String?
    let screen: SettingsScreen
    /// Which question of Help.
    var question: Int?
    /// Also searched, not shown.
    var words = ""

    var id: String { "\(page ?? "")/\(title)" }
}

enum SettingsIndex {
    /// Every page there is, with what is on it. A setting that is not listed here
    /// is one that search cannot find.
    private static let pages: [(screen: SettingsScreen, rows: [String])] = [
        (.root, ["Theme: glossy, flat", "Extra dark", "Reset settings", "Clear data"]),
        (.browser, [
            "Search engine", "Hide distractions", "Private browsing", "Desktop mode", "Find videos",
            "Press play automatically", "Keep page videos inline",
            "Clear cache", "Clear cookies", "Clear browsing history",
        ]),
        (.localVideos, ["Mark last played", "Show file extension"]),
        (.playback, [
            "Background playback", "Resume from last position", "Autoplay", "Player engine", "Default speed",
        ]),
        (.gestures, [
            "Swipe to seek", "Swipe for brightness", "Swipe for volume", "Pinch to zoom",
            "Double tap to skip", "Hold to speed up", "Skip interval", "Sensitivity",
        ]),
        (.subtitles, [
            "Preferred subtitle language", "Subtitle size", "Subtitle font", "Subtitle colour",
            "Bold subtitles", "Subtitle position", "Subtitle outline", "Subtitle background",
            "Text encoding", "Use embedded styles",
        ]),
        (.help, []),
        (.support, ["Report an issue", "Send an email"]),
        (.about, ["Check for updates", "Privacy policy", "Terms of use", "Share Panura", "Device info"]),
        (.whatsNew, []),
    ]

    /// Everything on the pages and in Help, in the order it is offered.
    static let hits: [SettingsHit] = {
        let places = pages.dropFirst().map { SettingsHit(title: $0.screen.title, screen: $0.screen) }
        let settings = pages.flatMap { page in
            page.rows.map {
                SettingsHit(title: $0, page: page.screen == .root ? nil : page.screen.title, screen: page.screen)
            }
        }
        let help = HelpEntry.all.enumerated().map { index, entry in
            SettingsHit(
                title: entry.question, page: "Help", screen: .help, question: index, words: entry.answer
            )
        }
        return places + settings + help
    }()

    /// Every word of `query` has to be there, in any order. What is found by its
    /// name comes before what is found by its page or its answer.
    static func matching(_ query: String, in hits: [SettingsHit] = hits) -> [SettingsHit] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        func hasAll(_ text: String) -> Bool {
            let text = text.lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        let named = hits.filter { hasAll($0.title) }
        let rest = hits.filter { !hasAll($0.title) && hasAll("\($0.title) \($0.page ?? "") \($0.words)") }
        return named + rest
    }
}
