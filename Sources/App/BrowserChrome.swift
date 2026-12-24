import SwiftUI

/// What the bar at the bottom needs to know about the browser, and what it can
/// ask of it. The bar is on Home too and the web view belongs to `BrowserView`;
/// this is the seam between them.
@MainActor
final class BrowserChrome: ObservableObject {
    static let shared = BrowserChrome()

    @Published var url: URL?
    @Published var title = ""
    @Published var loading = false
    /// How many videos the page has given up.
    @Published var foundCount = 0
    /// Bumped when Home's bar is pressed; Home owns its address screen.
    @Published var homeAddressRequest = 0

    var openAddress: () -> Void = {}
    var openOptions: () -> Void = {}
    var showFound: () -> Void = {}
    var reload: () -> Void = {}
    var stop: () -> Void = {}
    var switchPrivate: (Bool) -> Void = { _ in }
    var closePage: () -> Void = {}

    private init() {}
}

enum ShellMetrics {
    /// The status bar and the bars while browsing privately.
    static let privateGround = Color(hex: 0x2E2147)
    static let privateTint = Color(hex: 0xC7A9FF)
}
