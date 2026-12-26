import SwiftUI

/// What is in one playlist: channels, films and series, as posters or as rows.
///
/// Search and groups are in the bar at the bottom; the head only says what is
/// being looked at.
struct IPTVView: View {
    @ObservedObject private var store = IPTVStore.shared
    @ObservedObject private var watching = BrowsingStore.shared
    @AppStorage("iptv_layout") private var layout: IPTVLayout = .grid
    @Environment(\.screenEdges) private var edges

    @State private var query = ""
    @State private var group: String?
    @State private var pickingGroup = false
    @State private var openSeries: XtreamSeries?

    private var grid: Bool { layout == .grid }

    var body: some View {
        let groups = store.groupSizes
        FloatingPage {
            VStack(spacing: 0) {
                head
                // Asked for from the menu, with the old list still on screen.
                if store.isLoading, !isEmpty {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(PanuraTheme.accent)
                        .padding(.horizontal, 16)
                }
                list.swipesTabs(
                    store.section.index, of: store.hasCatalogue ? IPTVStore.Section.allCases.count : 1,
                    onSelect: pick
                )
            }
        } bar: {
            FloatingControls(home: true, onBack: { store.close() }) {
                FloatingField(text: $query, prompt: searchPrompt)
            } end: {
                // One group is no choice.
                if groups.count > 1 { GroupSeat(group: $group) { pickingGroup = true } }
            }
        }
        // A group chosen in Live means nothing in Movies.
        .onChange(of: store.section) { _ in
            group = nil
            query = ""
        }
        .floatingPanel(isPresented: $pickingGroup) {
            GroupPanel(groups: groups, selection: $group)
        }
        #if DEBUG
        .task {
            guard ScreenshotMode.isActive, ScreenshotMode.screen.hasSuffix("groups") else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            pickingGroup = true
        }
        #endif
        .sheet(item: $openSeries, onDismiss: { PlaybackSession.shared.flushPending() }) { show in
            SeriesSheet(show: show)
        }
    }

    private var isEmpty: Bool { store.section == .series ? store.series.isEmpty : store.listed.isEmpty }

    private var searchPrompt: String {
        switch store.section {
        case .live: return "Search channels"
        case .movies: return "Search movies"
        case .series: return "Search series"
        }
    }

    private func matches(_ name: String, _ itsGroup: String?) -> Bool {
        if let group, itsGroup != group { return false }
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || name.range(of: text, options: .caseInsensitive) != nil
    }

    // MARK: the head

    private var head: some View {
        HStack(spacing: 8) {
            if store.hasCatalogue {
                let sections = IPTVStore.Section.allCases
                GlassTabs(
                    labels: sections.map(\.label),
                    selected: store.section.index,
                    // No number until a section has been opened.
                    count: { index in
                        let size = size(of: sections[index])
                        return size > 0 ? shortCount(size) : nil
                    },
                    onSelect: pick
                )
            } else {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            GlassGlyph(
                icon: grid ? "list.bullet" : "square.grid.2x2",
                label: grid ? "Show a list" : "Show a grid"
            ) { layout = grid ? .list : .grid }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func pick(_ index: Int) {
        Task { await store.loadSection(IPTVStore.Section.allCases[index]) }
    }

    private func size(of section: IPTVStore.Section) -> Int {
        switch section {
        case .live: return store.channels.count
        case .movies: return store.movies.count
        case .series: return store.series.count
        }
    }

    private var summary: String {
        let all = store.channels.count
        guard all > 0 else { return "" }
        let total = all == 1 ? "1 channel" : "\(all.formatted()) channels"
        guard group != nil else { return total }
        return "\(store.channels.filter { $0.group == group }.count) of \(total)"
    }

    // MARK: the list

    @ViewBuilder
    private var list: some View {
        if isEmpty, store.isLoading {
            LoadingNote(text: "Loading the list…")
        } else if isEmpty {
            EmptyNote(
                icon: "tv.slash", title: "Nothing here",
                text: store.failure ?? "That playlist has nothing in this section."
            )
        } else if store.section == .series {
            rows(store.series.filter { matches($0.name, $0.group) }) { show in
                Button { openSeries = show } label: { grid ? AnyView(tile(show)) : AnyView(row(show)) }
                    .buttonStyle(.plain)
            }
        } else {
            rows(store.listed.filter { matches($0.name, $0.group) }) { channel in
                Button { play(channel) } label: { grid ? AnyView(tile(channel)) : AnyView(row(channel)) }
                    .buttonStyle(.plain)
                    .contextMenu { if store.section == .movies { filmActions(channel) } }
            }
        }
    }

    private func rows<Item: Identifiable, Cell: View>(
        _ items: [Item], @ViewBuilder cell: @escaping (Item) -> Cell
    ) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: grid ? 14 : 8) {
                ForEach(items) { cell($0) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            if items.isEmpty {
                Text("Nothing by that name.")
                    .font(.footnote)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .padding(.top, 24)
            }
            FloatingListEnd()
        }
        .scrollDismissesKeyboard(.immediately)
        // Another section, search or group is another list: from its top.
        .id("\(store.section.rawValue)|\(group ?? "")|\(layout.rawValue)")
    }

    private var columns: [GridItem] {
        guard grid else { return [GridItem(.flexible())] }
        let width = edges.size.width > 0 ? edges.size.width : 390
        return Array(
            repeating: GridItem(.flexible(), spacing: 10, alignment: .top),
            count: Self.across(width, posters: poster)
        )
    }

    /// Three posters side by side on any phone held upright, the widest of which is
    /// 440 points; a channel's logo is legible smaller, so one more of those.
    static func across(_ width: CGFloat, posters: Bool) -> Int {
        let films: Int
        switch width {
        case ..<480: films = 3
        case ..<600: films = 4
        case ..<840: films = 5
        case ..<1100: films = 6
        default: films = 7
        }
        return posters ? films : films + 1
    }

    // MARK: a channel or a film

    private var poster: Bool { store.section != .live }

    private func state(_ channel: M3UChannel) -> WatchState {
        store.section == .movies ? watching.watchState(channel.url.absoluteString) : .unseen
    }

    private func tile(_ channel: M3UChannel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Artwork(url: channel.logo, poster: poster, fallback: poster ? "film" : "tv", state: state(channel))
            tileName(channel.name)
        }
        .contentShape(Rectangle())
    }

    private func tile(_ show: XtreamSeries) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Artwork(url: show.cover, poster: true, fallback: "rectangle.stack")
            tileName(show.name)
        }
        .contentShape(Rectangle())
    }

    private func tileName(_ name: String) -> some View {
        Text(name)
            .font(.caption.weight(.medium))
            .foregroundStyle(PanuraTheme.onSurface)
            .multilineTextAlignment(.leading)
            // Two lines kept whether or not they are needed, or a row of tiles
            // has a ragged foot.
            .lineLimit(2, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ channel: M3UChannel) -> some View {
        let done = state(channel) == .finished
        return HStack(spacing: 12) {
            Artwork(url: channel.logo, poster: poster, fallback: poster ? "film" : "tv", state: state(channel))
                .frame(width: poster ? 46 : 56)
            names(channel.name, channel.group, faded: done)
            Image(systemName: done ? "checkmark.circle.fill" : "play.circle")
                .font(.system(size: 20))
                .foregroundStyle(done ? PanuraTheme.onSurfaceVariant : PanuraTheme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCard()
        .contentShape(GlassShape.card)
    }

    private func row(_ show: XtreamSeries) -> some View {
        HStack(spacing: 12) {
            Artwork(url: show.cover, poster: true, fallback: "rectangle.stack")
                .frame(width: 46)
            names(show.name, show.group, faded: false)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCard()
        .contentShape(GlassShape.card)
    }

    private func names(_ name: String, _ itsGroup: String?, faded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(.subheadline)
                .foregroundStyle(faded ? PanuraTheme.onSurfaceVariant : PanuraTheme.onSurface)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if group == nil, let itsGroup, !itsGroup.isEmpty {
                Text(itsGroup)
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func filmActions(_ channel: M3UChannel) -> some View {
        let address = channel.url.absoluteString
        if state(channel) == .finished {
            Button { watching.unmarkWatched(address) } label: {
                Label("Mark as unwatched", systemImage: "arrow.uturn.backward")
            }
        } else {
            Button { watching.markWatched(item(channel)) } label: {
                Label("Mark as watched", systemImage: "checkmark.circle")
            }
        }
        LaterButton(item: item(channel))
    }

    private func item(_ channel: M3UChannel) -> MediaItem {
        MediaItem(title: channel.name, url: channel.url, thumbnailURL: channel.logo)
    }

    private func play(_ channel: M3UChannel) {
        ShowQueues.shared.offer(
            Shows.queue(channel: channel, in: store.listed, source: store.open?.id.uuidString ?? "")
        )
        PlaybackSession.shared.play(item(channel))
    }
}

/// In the menu of a film or an episode.
struct LaterButton: View {
    let item: MediaItem

    var body: some View {
        let saved = BrowsingStore.shared.isWatchLater(item.url.absoluteString)
        Button { BrowsingStore.shared.toggleWatchLater(item) } label: {
            Label(saved ? "Remove from Watch Later" : "Watch later", systemImage: saved ? "xmark" : "clock")
        }
    }
}

private enum IPTVLayout: String {
    case grid, list
}

/// The picture of a tile or a row: a channel's logo fitted in a square, a film's
/// poster filling two by three.
struct Artwork: View {
    let url: URL?
    let poster: Bool
    let fallback: String
    var state: WatchState = .unseen

    var body: some View {
        Color.clear
            .aspectRatio(poster ? 2.0 / 3.0 : 1, contentMode: .fit)
            .overlay {
                RemoteImage(url: url) { phase in
                    if case .success(let image) = phase {
                        if poster {
                            image.resizable().scaledToFill()
                        } else {
                            image.resizable().scaledToFit().padding(8)
                        }
                    } else {
                        Image(systemName: fallback)
                            .font(.system(size: 19))
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
            }
            .overlay(alignment: .bottom) { WatchStrip(state: state) }
            .overlay(alignment: .topTrailing) {
                if state == .finished {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(PanuraTheme.onAccent, PanuraTheme.accent)
                        .padding(5)
                        .accessibilityLabel("Watched")
                }
            }
            .glass(GlassShape.round(12))
    }
}
