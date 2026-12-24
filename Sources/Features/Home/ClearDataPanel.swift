import SwiftUI
import WebKit

/// Clear Data, from Settings.
///
/// A checklist rather than one red button, because the things it removes are not
/// equally regretted. History, resume points and caches are traces, and are
/// ticked; Watch Later and shortcuts are lists somebody made, and cookies are
/// every sign-in they have, so those have to be asked for.
struct ClearDataPanel: View {
    @Environment(\.closePanel) private var close
    @ObservedObject private var store = BrowsingStore.shared

    @State private var browsingHistory = true
    @State private var watchHistory = true
    @State private var mostVisited = true
    @State private var cache = true
    @State private var watchLater = false
    @State private var bookmarks = false
    @State private var cookies = false
    @State private var working = false

    private var nothingChosen: Bool {
        !browsingHistory && !watchHistory && !mostVisited
            && !cache && !watchLater && !bookmarks && !cookies
    }

    var body: some View {
        FloatingPanel(title: "Clear Data", note: "Choose what to remove. This cannot be undone.") {
            GlassGroup {
                row("Browsing history and searches", $browsingHistory, first: true)
                row("Watch history", $watchHistory)
                row("Most visited", $mostVisited)
                row("Cached pages and images", $cache)
                row("Watch Later", $watchLater)
                row("Shortcuts", $bookmarks)
                row("Browser cookies", $cookies)
            }
            .disabled(working)
            PanelAction(
                text: working ? "Clearing…" : "Clear", icon: "trash", danger: true,
                enabled: !nothingChosen && !working, action: clear
            )
        }
    }

    private func row(_ title: String, _ on: Binding<Bool>, first: Bool = false) -> some View {
        VStack(spacing: 0) {
            if !first { GlassHairline(inset: 14) }
            Button { on.wrappedValue.toggle() } label: {
                HStack(spacing: 12) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(PanuraTheme.onSurface)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: on.wrappedValue ? "checkmark.square.fill" : "square")
                        .font(.system(size: 19))
                        .foregroundStyle(on.wrappedValue ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
        }
    }

    private func clear() {
        working = true
        Task {
            // The WebKit stores are the only asynchronous part, and they are
            // taken first so the rest cannot report success before they finish.
            var types: Set<String> = []
            if cache {
                types.formUnion([
                    WKWebsiteDataTypeDiskCache,
                    WKWebsiteDataTypeMemoryCache,
                    WKWebsiteDataTypeOfflineWebApplicationCache,
                ])
            }
            if cookies {
                // Local storage goes with them: a site's session is as often in
                // one as the other, and clearing half leaves a login that half
                // works.
                types.formUnion([
                    WKWebsiteDataTypeCookies,
                    WKWebsiteDataTypeLocalStorage,
                    WKWebsiteDataTypeSessionStorage,
                    WKWebsiteDataTypeIndexedDBDatabases,
                ])
            }
            if !types.isEmpty { await Self.removeWebsiteData(types) }
            // Posters, channel logos and favicons. They are a cache in the
            // same sense the web one is - re-fetchable, and the largest thing
            // on disk after it - so they go with the same toggle rather than
            // asking a second question nobody would answer differently.
            if cache { ImageStore.shared.clear() }

            if browsingHistory { store.clearBrowsingHistory() }
            if mostVisited { store.clearMostVisited() }
            // Both halves of the same idea: the resume points, and the marks
            // left by everything finished. The toggle says "watch history" and
            // a tick left behind on a film is exactly that.
            if watchHistory {
                store.clearWatching()
                store.clearWatchedMarks()
            }
            if watchLater { store.clearWatchLater() }
            if bookmarks { store.clearBookmarks() }

            working = false
            close(nil)
        }
    }

    private static func removeWebsiteData(_ types: Set<String>) async {
        await withCheckedContinuation { cont in
            WKWebsiteDataStore.default().removeData(
                ofTypes: types, modifiedSince: .distantPast
            ) { cont.resume() }
        }
    }
}
