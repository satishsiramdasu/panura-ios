import SwiftUI

/// What the header needs to know about the browser, and what it can ask of it.
///
/// The header belongs to the shell and the web view belongs to `BrowserView`;
/// this is the seam between them.
@MainActor
final class BrowserChrome: ObservableObject {
    static let shared = BrowserChrome()

    @Published var url: URL?
    @Published var title = ""
    @Published var menuOpen = false
    /// Bumped when Home's pill is pressed; Home owns its address screen.
    @Published var homeAddressRequest = 0

    var openAddress: () -> Void = {}
    var toggleMenu: () -> Void = {}
    var switchPrivate: (Bool) -> Void = { _ in }
    var closePage: () -> Void = {}

    private init() {}
}

enum ShellMetrics {
    static let height: CGFloat = 58
    /// The header while browsing privately.
    static let privateGround = Color(hex: 0x2E2147)
    static let privateTint = Color(hex: 0xC7A9FF)
}

/// Home's and the browser's header, fixed:
///
///     [ mark ] ( address pill ) [ TV ] [ downloads ]
struct ShellBar: View {
    let inBrowser: Bool
    let ground: Color
    let onHome: () -> Void
    let onDownloads: () -> Void

    @ObservedObject private var chrome = BrowserChrome.shared
    @ObservedObject private var session = BrowserSession.shared

    private var showPage: Bool {
        guard inBrowser, let url = chrome.url else { return false }
        return url.absoluteString != "about:blank"
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onHome) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Home")

            pill

            CastToolbarButton()
                .frame(width: 42, height: 44)
            DownloadsHeaderButton(action: onDownloads)
                .frame(width: 42, height: 44)
        }
        .padding(.horizontal, 6)
        .frame(height: ShellMetrics.height)
        .background(ground)
        .animation(.easeInOut(duration: 0.25), value: session.privateMode)
    }

    private var pill: some View {
        HStack(spacing: 2) {
            if inBrowser {
                Button { chrome.toggleMenu() } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .frame(width: 38, height: 38)
                        .background(
                            Circle().fill(chrome.menuOpen ? Color.white.opacity(0.10) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page options")
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 38, height: 38)
            }

            Button {
                if inBrowser {
                    chrome.openAddress()
                } else {
                    chrome.homeAddressRequest += 1
                }
            } label: {
                label
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search or enter website")

            if !inBrowser || session.privateMode {
                privateToggle
            }
        }
        .padding(.horizontal, 3)
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .background(
            session.privateMode
                ? ShellMetrics.privateTint.opacity(0.16)
                : PanuraTheme.surfaceVariant,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    @ViewBuilder
    private var label: some View {
        if showPage, let url = chrome.url {
            VStack(alignment: .leading, spacing: 0) {
                if !chrome.title.isEmpty {
                    Text(chrome.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .lineLimit(1)
                }
                Text(url.host ?? url.absoluteString)
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
            }
        } else {
            Text(session.privateMode ? "Search privately" : "Search or enter website")
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .lineLimit(1)
        }
    }

    private func flip(keepPage: Bool) {
        if inBrowser {
            chrome.switchPrivate(keepPage)
        } else {
            session.setPrivateMode(!session.privateMode, keepingPage: keepPage)
        }
    }

    @ViewBuilder
    private var privateToggle: some View {
        let glyph = Image(systemName: "eyeglasses")
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(session.privateMode ? ShellMetrics.privateTint : PanuraTheme.onSurfaceVariant)
            .frame(width: 38, height: 38)
            .contentShape(Rectangle())
        Group {
            // With a page open the switch costs that page, so it asks, in a
            // menu on the button itself. With none it just flips.
            if session.hasPage {
                Menu {
                    Section(PrivateSwitch.message(turningOn: !session.privateMode)) {
                        Button { flip(keepPage: true) } label: {
                            Label("Keep this page", systemImage: "doc")
                        }
                        Button(role: .destructive) { flip(keepPage: false) } label: {
                            Label("Close it", systemImage: "xmark")
                        }
                    }
                } label: {
                    glyph
                }
                .menuOrder(.fixed)
            } else {
                Button { flip(keepPage: true) } label: { glyph }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityLabel(session.privateMode ? "Turn off private browsing" : "Private browsing")
    }
}

/// The header of every page that is not Home or the browser:
///
///     [ mark ] Title ------------------ [ TV ] [ close ]
struct InnerPageHeader: View {
    let title: String
    let onClose: () -> Void

    /// The same padding, spacing and 42-point slots as `ShellBar`, with Close
    /// where Downloads is, so the mark and the TV button never move.
    var body: some View {
        HStack(spacing: 4) {
            Button(action: onClose) {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Home")

            Text(title)
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            CastToolbarButton()
                .frame(width: 42, height: 44)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurface)
                    .frame(width: 42, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 6)
        .frame(height: ShellMetrics.height)
        .background(AppChrome.bar)
    }
}
