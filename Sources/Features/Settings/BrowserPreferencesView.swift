import SwiftUI
import WebKit

struct BrowserPreferencesView: View {
    @AppStorage(SearchEngine.key) private var engine = SearchEngine.brave.rawValue
    /// Read by WebViewContainer at web-view creation.
    @AppStorage("ad_block") private var adBlock = true
    @AppStorage("auto_play_click") private var autoPlayClick = true
    @AppStorage("block_page_fullscreen") private var blockPageFullscreen = true
    /// The default for sites with no opinion of their own. The page
    /// options override it per site — see `SiteSettings`.
    @AppStorage("detection_enabled") private var detection = true
    /// The UA the browser starts on. The in-page menu still flips one session.
    @AppStorage("desktop_mode_default") private var desktopByDefault = false
    @ObservedObject private var session = BrowserSession.shared

    @State private var confirming: ClearTarget?
    @State private var done: ClearTarget?

    private enum ClearTarget: String, Identifiable {
        case cache, cookies, history
        var id: String { rawValue }

        var title: String {
            switch self {
            case .cache: return "Clear cache?"
            case .cookies: return "Clear cookies?"
            case .history: return "Clear history?"
            }
        }

        var message: String {
            switch self {
            case .cache: return "Cached images and files are deleted. Sites will load slower once."
            case .cookies: return "You will be signed out of every site you are logged in to."
            case .history: return "Your visited pages and Most Visited tiles are deleted."
            }
        }
    }

    var body: some View {
        SettingsList {
            SettingsSection {
                SettingsMenuRow(
                    icon: "magnifyingglass", title: "Search engine",
                    note: "Looks up what you type, and completes it as you type", first: true,
                    choices: SearchEngine.allCases.map { ($0.label, $0.rawValue) }, selection: $engine
                )
            }
            SettingsSection(title: "Privacy") {
                GlassSwitchRow(
                    icon: "shield.lefthalf.filled", title: "Hide distractions",
                    note: "Hide ads, pop-ups and trackers on every site", first: true, isOn: $adBlock
                )
                GlassSwitchRow(
                    icon: "eyeglasses", title: "Private browsing",
                    note: "Nothing is written to history, cookies live only while the session does",
                    isOn: Binding(get: { session.privateMode }, set: { session.setPrivateMode($0) })
                )
            }
            SettingsSection(
                title: "Display",
                footer: "Takes effect on the next page you open. The page options set it for one site at a time."
            ) {
                GlassSwitchRow(
                    icon: "desktopcomputer", title: "Desktop mode",
                    note: "Request the desktop version of websites by default", first: true,
                    isOn: $desktopByDefault
                )
            }
            SettingsSection(
                title: "Finding videos",
                footer: "The page options set Find videos, and what is hidden, for one site at a time."
            ) {
                GlassSwitchRow(
                    icon: "sparkle.magnifyingglass", title: "Find videos",
                    note: "Watch pages for playable streams. Off, the browser is only a browser",
                    first: true, isOn: $detection
                )
                // Meaningless while the one above is off.
                if detection {
                    GlassSwitchRow(
                        icon: "play.square", title: "Press play automatically",
                        note: "Some sites request nothing until their play button is pressed; Panura presses it for them",
                        isOn: $autoPlayClick
                    )
                    GlassSwitchRow(
                        icon: "rectangle.inset.filled", title: "Keep page videos inline",
                        note: "Pressing play keeps the video in the page; full screen only opens when you tap it. Applies to the next page you open",
                        isOn: $blockPageFullscreen
                    )
                }
            }
            SettingsSection(
                title: "Clear data", footer: "Shortcuts and Continue Watching are never touched by these."
            ) {
                row(.cache, "Clear cache", "Delete cached images and files", first: true)
                row(.cookies, "Clear cookies", "Delete all site cookies and login sessions")
                row(.history, "Clear browsing history", "Delete your visited pages history")
            }
        }
        .floatingPanel(item: $confirming) { target in
            FloatingAlert(title: target.title, text: target.message) {
                AlertButton("Cancel")
                AlertButton("Clear", icon: "trash", danger: true) { clear(target) }
            }
        }
    }

    private func row(_ target: ClearTarget, _ title: String, _ note: String, first: Bool = false) -> some View {
        GlassGroupRow(
            icon: done == target ? "checkmark" : "trash", title: title,
            note: done == target ? "Cleared" : note, first: first, action: { confirming = target }
        )
    }

    private func clear(_ target: ClearTarget) {
        switch target {
        case .cache:
            WKWebsiteDataStore.default().removeData(
                ofTypes: [
                    WKWebsiteDataTypeDiskCache,
                    WKWebsiteDataTypeMemoryCache,
                    WKWebsiteDataTypeOfflineWebApplicationCache,
                ],
                modifiedSince: .distantPast
            ) {}
        case .cookies:
            // Local storage goes with them: a site's session is as often in one
            // as the other, and clearing half of it leaves a login that half
            // works.
            WKWebsiteDataStore.default().removeData(
                ofTypes: [
                    WKWebsiteDataTypeCookies,
                    WKWebsiteDataTypeLocalStorage,
                    WKWebsiteDataTypeSessionStorage,
                    WKWebsiteDataTypeIndexedDBDatabases,
                ],
                modifiedSince: .distantPast
            ) {}
        case .history:
            BrowsingStore.shared.clearHistory()
        }
        done = target
    }
}
