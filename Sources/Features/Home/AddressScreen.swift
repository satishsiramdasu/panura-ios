import UIKit
import SwiftUI

/// Runs a state change with the sheet slide switched off.
///
/// `fullScreenCover` always arrives from the bottom, and the address screen is
/// not a sheet in any sense that matters: it replaces the pill it was opened
/// from, in place, and the keyboard is already coming up underneath. A third of
/// a second of travel before you can type reads as the app being slow to
/// respond to a tap. Both ends are silenced, because a screen that appears
/// instantly and then slides away is worse than either done consistently.
func withoutSheetAnimation(_ body: () -> Void) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction, body)
}

/// Which list an empty address field browses.
enum AddressSection: Int, CaseIterable {
    case searches, mostVisited, history

    var title: String {
        switch self {
        case .searches: return "Searches"
        case .mostVisited: return "Most visited"
        case .history: return "History"
        }
    }
}

/// Where an address or a search is typed, over Home and over a page.
///
/// The field is where the bar that opened it was, on the keyboard, with your
/// shortcuts right above it, or how the search engine completes what is typed.
/// What you did before starts at the top of the screen.
struct AddressScreen: View {
    /// The page the caller is on, offered back while nothing is typed.
    var currentURL = ""
    var currentTitle = ""
    let onNavigate: (String) -> Void
    let onDismiss: () -> Void

    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var session = BrowserSession.shared
    @State private var query = ""
    @State private var suggestions: [String] = []
    @State private var section = AddressSection.mostVisited
    @State private var clearing = false
    @State private var editing: SiteEntry?
    @State private var deleting: SiteEntry?
    @State private var sorting = false
    @State private var toast: String?
    @FocusState private var focused: Bool

    private var typed: String { query.trimmingCharacters(in: .whitespaces) }
    private var tint: Color { session.privateMode ? ShellMetrics.privateTint : PanuraTheme.accent }
    private var stripHeight: CGFloat { typed.isEmpty ? 84 : 44 }

    var body: some View {
        FloatingPage(extra: stripHeight, endsAbove: true) {
            VStack(spacing: 0) {
                if typed.isEmpty {
                    GlassTabs(
                        labels: AddressSection.allCases.map(\.title), selected: section.rawValue, onSelect: pick
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if typed.isEmpty { browsing } else { matching }
                        FloatingListEnd(extra: stripHeight + 12)
                    }
                    .padding(.top, 4)
                }
                // Scrolling means the typing is done.
                .scrollDismissesKeyboard(.immediately)
                // Another tab is another list: from its top.
                .id(typed.isEmpty ? section.rawValue : -1)
                .swipesTabs(
                    section.rawValue, of: typed.isEmpty ? AddressSection.allCases.count : 1, extra: stripHeight,
                    onSelect: pick
                )
            }
        } over: {
            Group { if typed.isEmpty { shortcuts } else { completions } }
                .frame(height: stripHeight)
        } bar: {
            GlassRow {
                FloatingField(
                    text: $query, prompt: session.privateMode ? "Search privately" : "Search or enter website",
                    keyboard: .webSearch, submit: .go, focus: $focused,
                    onSubmit: { if !typed.isEmpty { onNavigate(typed) } }
                ) {
                    if query.isEmpty { PrivateToggle() }
                }
                FloatingSeat { FloatingBarButton(icon: "xmark", label: "Close search", action: onDismiss) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 8)
            .swipesBack(onDismiss)
        }
        .toast($toast, foot: BarMetrics.space + stripHeight)
        .environment(\.playingCardShown, false)
        .environment(\.barFoot, 0)
        // Over the pile, and not the page of it that opened this.
        .environment(\.pageLevel, nil)
        .environment(\.backdropGlow, tint)
        .pageBackdrop()
        .ignoresSafeArea(.keyboard)
        .foregroundStyle(PanuraTheme.onSurface)
        .tint(PanuraTheme.accent)
        .onAppear { focused = true }
        .task(id: query) {
            let found = await SearchSuggestions.fetch(typed)
            // What was typed is already the first of them.
            suggestions = found.filter { $0.caseInsensitiveCompare(typed) != .orderedSame }
        }
        .confirmPanel(
            isPresented: $clearing, title: "Clear history?",
            text: "All browsing history will be deleted, and your most-visited websites will be cleared.",
            action: "Clear"
        ) { store.clearHistory() }
        .floatingPanel(item: $editing) { ShortcutEditor(entry: $0) }
        .floatingPanel(item: $deleting) { entry in
            FloatingAlert(title: "Remove Shortcut", text: "Remove \"\(entry.title)\" from your shortcuts?") {
                AlertButton("Cancel")
                AlertButton("Remove", icon: "trash", danger: true) { store.removeBookmark(url: entry.url) }
            }
        }
        .sheet(isPresented: $sorting) {
            AllShortcuts { address in
                sorting = false
                onNavigate(address)
            }
        }
    }

    // MARK: nothing typed

    private func pick(_ index: Int) { section = AddressSection(rawValue: index) ?? .mostVisited }

    @ViewBuilder
    private var browsing: some View {
        if !currentURL.isEmpty { currentPage }
        switch section {
        case .searches:
            ForEach(store.searches, id: \.self) { words in
                row(words, nil, fill: words) { glyph("magnifyingglass") }
                    .contextMenu { removal { store.removeSearch(words) } }
            }
            if store.searches.isEmpty { empty("What you search for shows here.") }
        case .mostVisited:
            let sites = store.mostVisited
            ForEach(sites) { entry in
                row(entry).contextMenu { removal { store.removeHostVisit(host: entry.host) } }
            }
            if sites.isEmpty { empty("Sites you open often show here.") }
        case .history:
            let pages = Array(store.recentlyVisited.prefix(30))
            if pages.isEmpty {
                empty("Pages you open show here.")
            } else {
                HStack {
                    heading("Recently visited")
                    Spacer()
                    Button("Clear history") { clearing = true }
                        .font(.footnote.weight(.medium))
                        .padding(.trailing, 16)
                }
                ForEach(pages) { entry in
                    row(entry).contextMenu { removal { store.removeHistory(url: entry.url) } }
                }
            }
        }
    }

    private func removal(_ action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) { Label("Remove", systemImage: "trash") }
    }

    /// The page you are on, and what else an address is for: to be sent, copied,
    /// or changed into another.
    private var currentPage: some View {
        HStack(spacing: 0) {
            Button { onNavigate(currentURL) } label: {
                HStack(spacing: 12) {
                    Favicon(entry: SiteEntry(url: currentURL, title: currentTitle), size: 30)
                    names(currentTitle.isEmpty ? currentURL : currentTitle, currentURL)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let url = URL(string: currentURL) {
                ShareLink(item: url) { cardGlyph("square.and.arrow.up") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share")
            }
            Button {
                UIPasteboard.general.string = currentURL
                toast = "Address copied"
            } label: { cardGlyph("doc.on.doc") }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy address")
            Button { query = currentURL } label: { cardGlyph("pencil") }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit address")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 56)
        .glassCard()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func cardGlyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15))
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
    }

    /// The sites you keep, one swipe wide and nearest the thumb.
    private var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(store.bookmarks) { entry in
                    Button { onNavigate(entry.url) } label: {
                        shortcut(entry.title.isEmpty ? entry.host : entry.title) {
                            Favicon(entry: entry, size: 26)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { editing = entry } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { deleting = entry } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                if store.bookmarks.isEmpty {
                    Text("Add a site from its page options and it shows here.")
                        .font(.footnote)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .padding(.horizontal, 4)
                } else {
                    Button { sorting = true } label: {
                        shortcut("All") {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 17))
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
        }
    }

    private func shortcut<Face: View>(_ name: String, @ViewBuilder face: () -> Face) -> some View {
        VStack(spacing: 5) {
            face()
                .frame(width: 44, height: 44)
                .glass(GlassShape.card)
            Text(name)
                .font(.caption2)
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(1)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
    }

    // MARK: something typed

    /// The words as typed first and always there: they need no network, so they
    /// never move under a finger. The rest grows sideways as it arrives.
    private var completions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill(typed, icon: Self.isAddress(typed) ? "link" : "magnifyingglass", main: true)
                ForEach(suggestions, id: \.self) { pill($0, icon: "magnifyingglass", main: false) }
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
        }
    }

    private func pill(_ text: String, icon: String, main: Bool) -> some View {
        Button { onNavigate(text) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                Text(text).font(.subheadline).lineLimit(1).frame(maxWidth: 220).fixedSize()
            }
            .foregroundStyle(main ? tint : PanuraTheme.onSurface)
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(tint.opacity(main ? 0.16 : 0))
            .glass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // To be changed into the search it nearly was.
        .contextMenu { Button("Put in the search box") { query = text } }
    }

    @ViewBuilder
    private var matching: some View {
        let sites = matches(store.mostVisited, 4)
        if !sites.isEmpty {
            heading("Most visited")
            ForEach(sites) { row($0) }
        }
        let pages = matches(store.recentlyVisited, 5)
        if !pages.isEmpty {
            heading("From history")
            ForEach(pages) { row($0) }
        }
    }

    private func matches(_ entries: [SiteEntry], _ limit: Int) -> [SiteEntry] {
        Array(entries.lazy.filter {
            $0.url.localizedCaseInsensitiveContains(typed) || $0.title.localizedCaseInsensitiveContains(typed)
        }.prefix(limit))
    }

    private static func isAddress(_ text: String) -> Bool {
        !text.contains(" ") && (text.hasPrefix("http://") || text.hasPrefix("https://") || text.contains("."))
    }

    // MARK: rows

    private func row(_ entry: SiteEntry) -> some View {
        row(entry.title.isEmpty ? entry.url : entry.title, entry.url, fill: entry.url) {
            Favicon(entry: entry, size: 20)
        }
    }

    private func row<Face: View>(
        _ title: String, _ note: String?, fill: String, @ViewBuilder face: () -> Face
    ) -> some View {
        HStack(spacing: 0) {
            Button { onNavigate(fill) } label: {
                HStack(spacing: 12) {
                    face()
                        .frame(width: 34, height: 34)
                        .glass(GlassShape.round(10))
                    names(title, note)
                }
                .padding(.leading, 16)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { query = fill } label: {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 48)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Put in the search box")
        }
        .frame(height: 52)
    }

    private func names(_ title: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurface)
            if let note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .truncationMode(.middle)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
    }
}

/// A shortcut's name and address.
private struct ShortcutEditor: View {
    let entry: SiteEntry
    @Environment(\.closePanel) private var close
    @State private var title: String
    @State private var address: String

    init(entry: SiteEntry) {
        self.entry = entry
        _title = State(initialValue: entry.title)
        _address = State(initialValue: entry.url)
    }

    private var isComplete: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            && !address.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        FloatingPanel(title: "Edit Shortcut") {
            PanelField(label: "Title", text: $title)
            PanelField(label: "Address", text: $address, keyboard: .URL)
            PanelButton(text: "Save", enabled: isComplete) {
                BrowsingStore.shared.updateBookmark(
                    original: entry.url,
                    title: title.trimmingCharacters(in: .whitespaces),
                    url: address.trimmingCharacters(in: .whitespaces)
                )
                close(nil)
            }
            .padding(.top, 4)
        }
    }
}

/// Every shortcut, to open, to put in order or to remove.
private struct AllShortcuts: View {
    let onOpen: (String) -> Void
    @ObservedObject private var store = BrowsingStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Shortcuts").font(.headline)
                    Text("Drag to put them in order.")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GlassGlyph(icon: "xmark", label: "Close") { dismiss() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 8)
            List {
                ForEach(store.bookmarks) { entry in
                    Button { onOpen(entry.url) } label: { SiteRow(entry: entry) }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                }
                .onDelete { offsets in
                    offsets.map { store.bookmarks[$0].url }.forEach { store.removeBookmark(url: $0) }
                }
                .onMove { store.moveBookmarks(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
        }
        .glassSheet()
    }
}

/// How the search engine would complete what is typed.
///
/// Debounced here rather than at the call site: the caller re-runs this on every
/// keystroke, and the query it was cancelled for is the one that should never
/// have gone out.
enum SearchSuggestions {
    static func fetch(_ query: String) async -> [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        // A URL needs no completions, and asking would leak the address.
        guard !q.isEmpty, !q.contains("://"), !q.hasPrefix("www.") else { return [] }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return [] }

        var request = URLRequest(url: SearchEngine.current.completions(for: q))
        request.timeoutInterval = 3
        // Bing completes nothing for a caller that does not look like a browser.
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 "
                + "(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [] }
        // ["query", ["sug1", "sug2", …]]
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              root.count > 1, let list = root[1] as? [String] else { return [] }
        return Array(list.prefix(6))
    }
}

/// Favicon + title + host row, shared by the Home sheets.
struct SiteRow: View {
    let entry: SiteEntry

    var body: some View {
        HStack(spacing: 12) {
            Favicon(entry: entry, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(entry.host)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

/// Rounded favicon with a globe placeholder while it loads (or if it 404s).
struct Favicon: View {
    let entry: SiteEntry
    var size: CGFloat = 32

    var body: some View {
        RemoteImage(url: entry.faviconURL) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            Image(systemName: "globe")
                .font(.system(size: size * 0.5))
                .foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}
