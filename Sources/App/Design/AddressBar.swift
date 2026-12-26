import SwiftUI

/// The app's one bar on Home and in the browser, at the bottom where a thumb is.
///
///     Home        ( Search or enter website  ◐ ) (↓)
///     On a page   (⌂) ( ≡  example.com  ↻ ) (↓)
///     Videos      (⌂) ( ≡  example.com  ↻ ) (↓) (▶)
struct AddressBar: View {
    let inBrowser: Bool

    @ObservedObject private var chrome = BrowserChrome.shared
    @ObservedObject private var session = BrowserSession.shared

    private var onPage: Bool { inBrowser && session.hasPage }

    var body: some View {
        GlassRow {
            if inBrowser {
                FloatingSeat {
                    FloatingBarButton(icon: "house", label: "Home") { Shell.shared.open(.home) }
                }
            }
            pill
            FloatingSeat { SavedVideosButton() }
            if inBrowser, chrome.foundCount > 0 {
                FoundButton(count: chrome.foundCount) { chrome.showFound() }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        // Over the whole row and not over the button, which is the last in it:
        // the row's glass is drawn above anything inside the row that is not.
        .overlay(alignment: .topTrailing) {
            // From one on: whoever closed the sheet still sees there is a video.
            if inBrowser, chrome.foundCount > 0 {
                FoundCount(count: chrome.foundCount)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(.spring(response: 0.32, dampingFraction: 0.8), value: chrome.foundCount > 0)
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if onPage {
                pillButton("line.3.horizontal", "Page options") { chrome.openOptions() }
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 42, height: BarMetrics.height)
            }
            Button {
                if inBrowser { chrome.openAddress() } else { chrome.homeAddressRequest += 1 }
            } label: {
                Text(title)
                    .font(.subheadline.weight(onPage ? .medium : .regular))
                    .foregroundStyle(onPage ? PanuraTheme.onSurface : PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onPage ? .center : .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(onPage ? "Address, \(title)" : title)
            if session.privateMode || !onPage { PrivateToggle() }
            if onPage {
                pillButton(
                    chrome.loading ? "xmark" : "arrow.clockwise", chrome.loading ? "Stop" : "Reload"
                ) { chrome.loading ? chrome.stop() : chrome.reload() }
            }
        }
        .frame(height: BarMetrics.height)
        .floatingGlass(Capsule(), tint: session.privateMode ? ShellMetrics.privateTint : nil)
    }

    private var title: String {
        if onPage, let url = chrome.url {
            guard let host = url.host else { return url.absoluteString }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return session.privateMode ? "Search privately" : "Search or enter website"
    }

    private func pillButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurface)
                .frame(width: 42, height: BarMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Private browsing on and off. With a page open it asks what becomes of it: the
/// new session starts without the page, unless you say otherwise.
struct PrivateToggle: View {
    @ObservedObject private var session = BrowserSession.shared

    var body: some View {
        Group {
            if session.hasPage {
                Menu {
                    Section(PrivateSwitch.message(turningOn: !session.privateMode)) {
                        Button { flip(keepPage: true) } label: { Label("Keep this page", systemImage: "doc") }
                        Button(role: .destructive) { flip(keepPage: false) } label: {
                            Label("Close it", systemImage: "xmark")
                        }
                    }
                } label: { glyph }
                    .menuOrder(.fixed)
            } else {
                Button { flip(keepPage: true) } label: { glyph }
                    .buttonStyle(.plain)
            }
        }
        .accessibilityLabel(session.privateMode ? "Turn off private browsing" : "Private browsing")
    }

    private var glyph: some View {
        Image(systemName: "eyeglasses")
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(session.privateMode ? ShellMetrics.privateTint : PanuraTheme.onSurfaceVariant)
            .frame(width: 42, height: BarMetrics.height)
            .contentShape(Rectangle())
    }

    private func flip(keepPage: Bool) {
        // In front, the browser does it itself: it has a page to put away.
        if Shell.shared.section == .web {
            BrowserChrome.shared.switchPrivate(keepPage)
        } else {
            session.setPrivateMode(!session.privateMode, keepingPage: keepPage)
        }
    }
}

/// How many videos the page has, on the corner of [FoundButton].
private struct FoundCount: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 10, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.black)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.white, in: Capsule())
            .offset(x: 4, y: -4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The browser's gold button, there once a page has a video to show.
struct FoundButton: View {
    let count: Int
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        FloatingAccentSeat(
            icon: "play.fill", label: count == 1 ? "1 video found" : "\(count) videos found", action: action
        )
        .scaleEffect(pulse ? 1.12 : 1)
        .onChange(of: count) { _ in
            withAnimation(.easeOut(duration: 0.14)) { pulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { pulse = false }
            }
        }
    }
}

/// The page the browser is holding, or was last on, over Home's bar.
struct FloatingPageCard: View {
    let title: String
    let note: String
    /// Still loaded in the browser, rather than somewhere to go back to.
    let open: Bool
    let entry: SiteEntry
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    Favicon(entry: entry, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PanuraTheme.onSurface)
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(open ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 42, height: BarMetrics.pageCard)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Close page" : "Hide")
        }
        .padding(.leading, 12)
        .frame(height: BarMetrics.pageCard)
        .floatingGlass(GlassShape.round(16))
        .padding(.horizontal, 12)
        .padding(.bottom, BarMetrics.pageCardSpace - BarMetrics.pageCard)
    }
}
