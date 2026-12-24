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
                list
            }
        } bar: {
            FloatingControls(home: true, onBack: { store.close() }) {
                FloatingField(text: $query, prompt: searchPrompt)
            } end: {
                // One group is no choice.
                if groups.count > 1 { groupSeat }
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
                    selected: sections.firstIndex(of: store.section) ?? 0,
                    // No number until a section has been opened.
                    count: { index in
                        let size = size(of: sections[index])
                        return size > 0 ? shortCount(size) : nil
                    },
                    onSelect: { index in Task { await store.loadSection(sections[index]) } }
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
        let across: Int
        switch width {
        case ..<420: across = 3
        case ..<600: across = 4
        case ..<840: across = 5
        case ..<1100: across = 6
        default: across = 7
        }
        return Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: across)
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

    // MARK: groups

    /// Which group the list is filtered to. Named, not a glyph that lights up: a
    /// group hides most of what a server has, and somebody who cannot see which
    /// one it is thinks the server is empty.
    private var groupSeat: some View {
        HStack(spacing: 0) {
            Button { pickingGroup = true } label: {
                Text(group ?? "Groups")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(group == nil ? PanuraTheme.onSurface : PanuraTheme.accent)
                    .lineLimit(1)
                    .frame(maxWidth: 104)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 16)
                    .padding(.trailing, group == nil ? 16 : 0)
                    .frame(height: BarMetrics.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.map { "Change group, \($0)" } ?? "Pick a group")
            if group != nil {
                FieldGlyph(icon: "xmark", label: "Show all groups", tint: PanuraTheme.accent) { group = nil }
                    .padding(.trailing, 4)
            }
        }
        .floatingGlass(Capsule(), tint: group == nil ? nil : PanuraTheme.accent)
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

/// The groups side by side, as many to a line as fit, so that twenty are a
/// glance and not a column.
private struct GroupPanel: View {
    let groups: [String: Int]
    @Binding var selection: String?

    /// Above this many there is a search: over their names, not what is in them.
    private static let searchFrom = 20
    /// As many as are laid out at once; a subscription can have three hundred.
    private static let atOnce = 60

    @Environment(\.closePanel) private var close
    @Environment(\.screenEdges) private var edges
    @State private var query = ""
    @State private var showsAll = false

    var body: some View {
        let matching = matches
        let first = showsAll ? matching : Array(matching.prefix(Self.atOnce))
        VStack(spacing: 0) {
            FloatingPanel(title: "Groups") {
                FlowLayout {
                    if query.isEmpty { pill("All", nil, selection == nil) { pick(nil) } }
                    // The one in use is always there to be seen.
                    if let selection, matching.contains(selection), !first.contains(selection) {
                        pill(selection, groups[selection], true) { close(nil) }
                    }
                    ForEach(first, id: \.self) { name in
                        pill(name, groups[name], selection == name) { pick(name) }
                    }
                    if first.count < matching.count {
                        pill("\(matching.count - first.count) more", nil, false) { showsAll = true }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if matching.isEmpty {
                    Text("No group by that name.")
                        .font(.footnote)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                }
            }
            .frame(maxHeight: (edges.size.height > 0 ? edges.size.height : 800) * 0.5)
            if groups.count > Self.searchFrom {
                FloatingField(text: $query, prompt: "Search \(groups.count) groups")
                    .padding([.horizontal, .bottom], 14)
            }
        }
    }

    /// Biggest first: a playlist trails off into groups of one channel each.
    private var matches: [String] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return groups
            .filter { text.isEmpty || $0.key.range(of: text, options: .caseInsensitive) != nil }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }

    private func pick(_ name: String?) {
        selection = name
        close(nil)
    }

    private func pill(_ name: String, _ count: Int?, _ chosen: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(name)
                    .font(.subheadline.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? PanuraTheme.accent : PanuraTheme.onSurface)
                if let count {
                    Text(shortCount(count))
                        .font(.caption2)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(PanuraTheme.accent.opacity(chosen ? 0.16 : 0))
            .glass(GlassShape.control)
            .contentShape(GlassShape.control)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
