import SwiftUI

/// The three lists of what somebody watches.
enum LibraryTab: CaseIterable {
    case watching, history, later

    /// What Home's first row holds: what has been played.
    static let watched: [LibraryTab] = [.watching, .history]

    /// A third of a phone wide, three of them side by side.
    var label: String {
        switch self {
        case .watching: return "Continue"
        case .history: return "History"
        case .later: return "Watch Later"
        }
    }

    /// Which of the two Home shows: the one that was picked, or else the first
    /// with something in it. Nil for no section at all.
    static func onHome(picked: LibraryTab?, count: (LibraryTab) -> Int) -> LibraryTab? {
        watched.first { count($0) > 0 }.map { picked ?? $0 }
    }
}

/// What Home's second row holds: what somebody kept to watch, on the web or on
/// the phone.
enum KeptList: String {
    case later = "Watch Later"
    case saved = "Saved Offline"

    /// The ones with something in them. Two share the row as tabs; one has it to
    /// itself.
    static func filled(later: Int, saved: Int) -> [KeptList] {
        (later > 0 ? [.later] : []) + (saved > 0 ? [.saved] : [])
    }
}

/// Everything the app remembers about what you watch: what you are part-way
/// through, what you set aside, and what you finished.
struct LibraryPage: View {
    let tab: LibraryTab

    @ObservedObject private var shell = Shell.shared
    @ObservedObject private var store = BrowsingStore.shared
    /// One search for each list.
    @State private var queries = [LibraryTab: String]()
    @State private var clearing = false
    @State private var busy: String?

    private var count: Int { store.count(of: tab) }
    private var place: Int { LibraryTab.allCases.firstIndex(of: tab) ?? 0 }

    private func pick(_ index: Int) { shell.library = LibraryTab.allCases[index] }

    var body: some View {
        InnerPage(title: "Library", options: options) {
            FloatingPage {
                VStack(spacing: 8) {
                    GlassTabs(
                        labels: LibraryTab.allCases.map(\.label), selected: place,
                        count: { index in
                            let count = store.count(of: LibraryTab.allCases[index])
                            return count == 0 ? nil : shortCount(count)
                        },
                        onSelect: pick
                    )
                    .padding(.horizontal, 16)
                    Group { if count == 0 { empty } else { list } }
                        .swipesTabs(place, of: LibraryTab.allCases.count, onSelect: pick)
                }
            } bar: {
                FloatingControls(home: shell.homeUnderLibrary, onBack: { shell.closeLibrary() }) {
                    if count > 0 {
                        FloatingField(text: query, prompt: prompt)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .confirmPanel(
            isPresented: $clearing, title: "\(clearTitle)?", text: clearNote, action: "Clear", onConfirm: clear
        )
    }

    // MARK: lists

    private var query: Binding<String> {
        Binding(get: { queries[tab] ?? "" }, set: { queries[tab] = $0 })
    }

    private func matches(_ parts: String...) -> Bool {
        let wanted = (queries[tab] ?? "").trimmingCharacters(in: .whitespaces)
        return wanted.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(wanted) }
    }

    private var list: some View {
        List {
            Group {
                switch tab {
                case .watching: watching
                case .history: history
                case .later: later
                }
                FloatingListEnd()
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // Its own place in each list, and no rows sliding between them.
        .id(tab)
    }

    @ViewBuilder
    private var watching: some View {
        let entries = store.continueWatching.filter { matches($0.title, $0.url) }
        ForEach(entries) { entry in
            LibraryRow(
                title: entry.title, icon: entry.isExpired ? "safari" : "play.circle",
                expired: entry.isExpired, busy: busy == entry.url, action: { open(entry) }
            ) {
                PlayedThumb(picture: entry.picture, fallback: entry.isLocal ? "film" : "link")
            } line: {
                if let left = entry.timeLeftLabel {
                    VStack(spacing: 4) {
                        ProgressView(value: entry.progress).tint(PanuraTheme.accent)
                        HStack {
                            Text(Self.clock(entry.position))
                            Spacer(minLength: 8)
                            Text(left)
                        }
                    }
                } else {
                    Text(entry.isUpNext ? "Next episode" : "Opened \(Self.ago(entry.updated))")
                }
            }
            .contextMenu {
                Button { withAnimation { store.markWatched(entry) } } label: {
                    Label("Mark as watched", systemImage: "checkmark.circle")
                }
                remove { store.removeCard(entry) }
            }
        }
        footer(entries.isEmpty ? "No matches" : "Hold a video to remove it or mark it as watched.")
    }

    @ViewBuilder
    private var history: some View {
        let entries = store.watchedLog.filter { matches($0.title, $0.url) }
        ForEach(entries) { entry in
            LibraryRow(
                title: entry.title, icon: entry.isExpired ? "safari" : "arrow.clockwise",
                expired: entry.isExpired, busy: busy == entry.url, action: { open(entry) }
            ) {
                PlayedThumb(picture: entry.picture, fallback: entry.isLocal ? "film" : "globe")
            } line: {
                Text("Watched \(Self.ago(entry.finished))")
            }
            .contextMenu { remove { store.unmarkWatched(entry.url) } }
        }
        footer(entries.isEmpty ? "No matches" : "Hold a video to remove it.")
    }

    @ViewBuilder
    private var later: some View {
        let entries = store.watchLater.filter { matches($0.title, $0.url) }
        ForEach(entries) { entry in
            let local = entry.isLocal == true
            LibraryRow(
                title: entry.title, icon: local || entry.stream != nil ? "play.circle" : "globe",
                busy: busy == entry.url, action: { open(entry) }
            ) {
                if local {
                    LibraryThumb(localIdentifier: entry.url)
                } else {
                    PosterThumb(
                        url: entry.poster.flatMap(URL.init(string:)),
                        alternate: entry.posterAlt.flatMap(URL.init(string:)),
                        fallback: entry.stream == nil ? "globe" : "film",
                        width: LibraryRowMetrics.width, height: LibraryRowMetrics.height, corner: 10
                    )
                }
            } line: {
                Text(local ? "On this device" : entry.host).lineLimit(1)
            }
            .contextMenu { remove { store.removeWatchLater(url: entry.url) } }
        }
        footer(entries.isEmpty ? "No matches" : "Hold a video to remove it.")
    }

    private func remove(_ action: @escaping () -> Void) -> some View {
        Button(role: .destructive) { withAnimation { action() } } label: {
            Label("Remove", systemImage: "trash")
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    // MARK: opening one

    /// The video, or for a dead link the page it came from.
    private func open(_ entry: ResumeEntry) {
        if entry.isExpired {
            if let page = entry.sourcePage { shell.browse(page.absoluteString) }
        } else if entry.isLocal {
            play(entry.mediaItem, seconds: entry.duration) { store.markExpired(url: entry.url) }
        } else {
            PlaybackSession.shared.play(entry.mediaItem)
        }
    }

    /// Checked first. `onGone` is not called for a library video, which may only
    /// be out of reach in iCloud.
    private func play(_ item: MediaItem, seconds: Double = 0, onGone: @escaping () -> Void) {
        guard busy == nil else { return }
        busy = item.url.absoluteString
        Task {
            let found = await BrowsingStore.playable(item, seconds: seconds)
            busy = nil
            if let found {
                PlaybackSession.shared.play(found)
            } else if !LocalVideosModel.isLibrary(item) {
                onGone()
            }
        }
    }

    /// Checked first: a link found a week ago is signed and long dead, and a row
    /// that says so says more than a player that fails. Only when it is pressed,
    /// because this list is long and mostly old.
    private func open(_ entry: WatchedEntry) {
        if entry.isExpired {
            if let site = entry.site { shell.browse(site) }
            return
        }
        play(entry.mediaItem) { store.markWatchedExpired(url: entry.url) }
    }

    /// The page, not the stream found on it: that address dies within hours. A
    /// library video's file is asked for now, as Photos may not have had it when
    /// it was saved.
    private func open(_ entry: SiteEntry) {
        if let film = entry.stream {
            PlaybackSession.shared.play(film)
            return
        }
        guard entry.isLocal == true else {
            shell.browse(entry.url)
            return
        }
        guard busy == nil else { return }
        busy = entry.url
        Task {
            defer { busy = nil }
            guard let url = await LocalVideosModel.resolveURL(localIdentifier: entry.url) else { return }
            PlaybackSession.shared.play(.library(entry.url, title: entry.title, url: url))
        }
    }

    // MARK: words

    private var options: [PageOption] {
        var options = [PageOption]()
        let expired = store.expiredWatching.count
        if tab == .watching, expired > 0 {
            options.append(PageOption(
                title: "Remove \(expired) expired", icon: "link", danger: true,
                action: { store.removeExpiredWatching() }
            ))
        }
        if count > 0 {
            options.append(PageOption(title: clearTitle, icon: "trash", danger: true) { clearing = true })
        }
        return options
    }

    private var clearTitle: String {
        switch tab {
        case .watching: return "Clear unfinished"
        case .history: return "Clear watch history"
        case .later: return "Clear watch later"
        }
    }

    private var clearNote: String {
        switch tab {
        case .watching: return "The videos stay where they are. Only the places you stopped at go."
        case .history: return "Only the list goes. No video is deleted."
        case .later: return "Everything here is removed. Nothing is deleted from this device."
        }
    }

    private func clear() {
        switch tab {
        case .watching: store.clearWatching()
        case .history: store.clearWatchedMarks()
        case .later: store.clearWatchLater()
        }
        queries[tab] = nil
    }

    private var prompt: String {
        switch tab {
        case .watching: return "Search unfinished videos"
        case .history: return "Search watch history"
        case .later: return "Search watch later"
        }
    }

    @ViewBuilder
    private var empty: some View {
        switch tab {
        case .watching:
            EmptyNote(
                icon: "play.circle", title: "Nothing in progress",
                text: "Videos you stop part-way through wait here, at the moment you left them."
            )
        case .history:
            EmptyNote(
                icon: "checkmark.circle", title: "Nothing finished yet",
                text: "Videos you watch to the end are listed here, so you can find them again."
            )
        case .later:
            EmptyNote(
                icon: "clock", title: "Nothing saved yet",
                text: "Tap the clock beside a found video, or hold a film in a playlist or a video on this device, and it waits here."
            )
        }
    }

    private static func ago(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// `8:07`, `1:12:40`: hours only when there are any.
    private static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

extension BrowsingStore {
    func count(of tab: LibraryTab) -> Int {
        switch tab {
        case .watching: return continueWatching.count
        case .later: return watchLater.count
        case .history: return watchedLog.count
        }
    }
}

private enum LibraryRowMetrics {
    static let width: CGFloat = 112
    static let height: CGFloat = 63
}

/// A picture, a title over one line about it, and what a tap does.
private struct LibraryRow<Thumb: View, Line: View>: View {
    let title: String
    let icon: String
    var expired = false
    var busy = false
    let action: () -> Void
    @ViewBuilder var thumb: Thumb
    @ViewBuilder var line: Line

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                thumb.opacity(expired ? 0.45 : 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(expired ? PanuraTheme.onSurfaceVariant : PanuraTheme.onSurface)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Group {
                        if expired {
                            Label("Link expired", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(PanuraTheme.error)
                        } else {
                            line
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 18))
                            .foregroundStyle(PanuraTheme.accent)
                    }
                }
                .frame(width: 24)
            }
            .padding(8)
            .padding(.trailing, 6)
            .glassCard()
            .contentShape(GlassShape.card)
            .contentShape(.contextMenuPreview, GlassShape.card)
        }
        .buttonStyle(.plain)
    }
}

/// The picture of something played, wherever there is one.
private struct PlayedThumb: View {
    let picture: HomePosterCard.Picture
    let fallback: String
    @State private var image: UIImage?

    var body: some View {
        PosterThumb(
            image: image, fallback: fallback,
            width: LibraryRowMetrics.width, height: LibraryRowMetrics.height, corner: 10
        )
        .task(id: picture) {
            image = await picture.image(
                size: CGSize(width: LibraryRowMetrics.width * 3, height: LibraryRowMetrics.height * 3)
            )
        }
    }
}

/// A library video's own frame, asked of Photos: it may have been edited since it
/// was set aside.
private struct LibraryThumb: View {
    let localIdentifier: String
    @State private var image: UIImage?

    var body: some View {
        PosterThumb(
            image: image, fallback: "film",
            width: LibraryRowMetrics.width, height: LibraryRowMetrics.height, corner: 10
        )
        .task(id: localIdentifier) {
            guard image == nil else { return }
            image = await LocalVideosModel.thumbnail(
                localIdentifier: localIdentifier,
                size: CGSize(width: LibraryRowMetrics.width * 3, height: LibraryRowMetrics.height * 3)
            )
        }
    }
}
