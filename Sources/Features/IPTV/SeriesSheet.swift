import SwiftUI

/// One series: its seasons, and the episodes in each.
///
/// **It opens where you stopped.** Somebody five episodes into a season does
/// not want to arrive at episode one and scroll; the list lands on the one they
/// were watching, or on the one after the last they finished. That is the whole
/// reason the watched marks exist.
struct SeriesSheet: View {
    let show: XtreamSeries

    @ObservedObject private var store = IPTVStore.shared
    @ObservedObject private var watching = BrowsingStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var seasons: [XtreamSeason] = []
    @State private var loading = true
    /// Which season is showing, or nil for all of them — which is the default,
    /// because a list that opens already filtered hides most of what it is for.
    @State private var season: Int?
    /// Remembered across series: somebody who wants the newest episode first
    /// wants it for every series, not for one.
    @AppStorage("iptv_episodes_newest") private var newestFirst = false
    /// The row to open on, worked out once the episodes land.
    @State private var landing: String?

    /// An episode and the season it came from, so a list of all of them can
    /// still say which is which.
    private struct Row: Identifiable {
        let id: String
        let season: Int
        let episode: XtreamEpisode
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(show.name)
                    .font(.headline)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                GlassGlyph(icon: "xmark", label: "Close") { dismiss() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 8)
            if loading {
                LoadingNote(text: "Loading the episodes…")
            } else if seasons.isEmpty {
                EmptyNote(
                    icon: "rectangle.stack", title: "No episodes",
                    text: "The server lists none for this series."
                )
            } else {
                list
            }
        }
        .glassSheet()
        .task {
            seasons = await store.episodes(of: show)
            loading = false
            landing = resumePoint()
        }
    }

    // MARK: the list

    private var rows: [Row] {
        let picked = season.map { number in seasons.filter { $0.number == number } } ?? seasons
        let ascending = flatten(picked)
        return newestFirst ? ascending.reversed() : ascending
    }

    private func flatten(_ list: [XtreamSeason]) -> [Row] {
        list.flatMap { entry in
            entry.episodes.map {
                Row(id: "\(entry.number)x\($0.id)", season: entry.number, episode: $0)
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            filterBar
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { row in
                            Button { play(row) } label: { episodeRow(row) }
                                .buttonStyle(.plain)
                                .id(row.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .onChange(of: landing) { _ in jump(scroller) }
                .onAppear { jump(scroller) }
            }
        }
    }

    /// Scrolls to the landing row, a beat after the list exists.
    ///
    /// Not immediately: on the pass that creates the list there is nothing to
    /// scroll yet and the proxy quietly does nothing.
    private func jump(_ scroller: ScrollViewProxy) {
        guard let target = landing else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            withAnimation(.easeOut(duration: 0.25)) {
                scroller.scrollTo(target, anchor: .center)
            }
        }
    }

    /// The episode to open on: the one part-way through, else the one after
    /// the last one finished. Nil for a series nobody has started, which opens
    /// at the top like anything else.
    private func resumePoint() -> String? {
        let ascending = flatten(seasons)
        if let partial = ascending.last(where: {
            if case .partial = state(of: $0) { return true }
            return false
        }) {
            return partial.id
        }
        guard let finished = ascending.lastIndex(where: { state(of: $0) == .finished }) else {
            return nil
        }
        let next = finished + 1
        return next < ascending.count ? ascending[next].id : ascending[finished].id
    }

    private func state(of row: Row) -> WatchState {
        watching.watchState(row.episode.url.absoluteString)
    }

    // MARK: the controls

    private var filterBar: some View {
        HStack(spacing: 8) {
            if seasons.count > 1 {
                Menu {
                    Picker("Season", selection: Binding(
                        get: { season ?? -1 },
                        set: { season = $0 < 0 ? nil : $0 }
                    )) {
                        Text("All seasons").tag(-1)
                        ForEach(seasons) { Text("Season \($0.number)").tag($0.number) }
                    }
                } label: {
                    pill(season.map { "Season \($0)" } ?? "All seasons", glyph: "chevron.down")
                }
            }

            Spacer(minLength: 0)

            Menu {
                Picker("Order", selection: $newestFirst) {
                    Text("Oldest first").tag(false)
                    Text("Newest first").tag(true)
                }
            } label: {
                pill(newestFirst ? "Newest first" : "Oldest first", glyph: "arrow.up.arrow.down")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func pill(_ title: String, glyph: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Image(systemName: glyph)
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(PanuraTheme.onSurface)
        .padding(.horizontal, 12)
        .frame(height: GlassShape.controlSize)
        .buttonGlass(GlassShape.control)
        .contentShape(GlassShape.control)
    }

    // MARK: a row

    private func episodeRow(_ row: Row) -> some View {
        let state = state(of: row)
        let done = state == .finished
        return HStack(spacing: 12) {
            still(row, state: state)

            VStack(alignment: .leading, spacing: 3) {
                Text(title(row))
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(done ? PanuraTheme.onSurfaceVariant : PanuraTheme.onSurface)
                // The bar replaces the synopsis rather than joining it: where
                // you stopped is the more useful of the two, and both makes a
                // row tall enough to show three episodes a screen.
                if case .partial(let fraction) = state {
                    ProgressView(value: fraction)
                        .tint(PanuraTheme.accent)
                } else if let plot = row.episode.plot, !plot.isEmpty {
                    Text(plot)
                        .font(.caption2)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)
            Image(systemName: done ? "checkmark.circle.fill" : "play.circle")
                .font(.system(size: 18))
                .foregroundStyle(done ? PanuraTheme.onSurfaceVariant : PanuraTheme.accent)
        }
        .padding(8)
        .padding(.trailing, 4)
        .glassCard()
        .contentShape(GlassShape.card)
        // The way out of a mark the player got wrong — a stream that reports a
        // nonsense duration can finish itself seconds in — and the way to mark
        // an episode watched elsewhere.
        .contextMenu {
            Button {
                if done {
                    watching.unmarkWatched(row.episode.url.absoluteString)
                } else {
                    watching.markWatched(item(row))
                }
            } label: {
                done
                    ? Label("Mark as unwatched", systemImage: "arrow.uturn.backward")
                    : Label("Mark as watched", systemImage: "checkmark.circle")
            }
            LaterButton(item: item(row))
        }
    }

    private func still(_ row: Row, state: WatchState) -> some View {
        Rectangle()
            .fill(PanuraTheme.surfaceContainerHigh)
            .frame(width: 112, height: 63)
            .overlay {
                RemoteImage(url: row.episode.still) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 18))
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
            }
            .overlay(alignment: .bottom) { WatchStrip(state: state) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .opacity(state == .finished ? 0.55 : 1)
    }

    /// `S2 E5 · Title` while every season is showing, `5. Title` inside one.
    private func title(_ row: Row) -> String {
        season == nil && seasons.count > 1
            ? "S\(row.season) E\(row.episode.number) · \(row.episode.title)"
            : "\(row.episode.number). \(row.episode.title)"
    }

    /// What gets played, and what a hand-made watched mark records — the same
    /// thing either way, so history and the player agree on the title.
    private func item(_ row: Row) -> MediaItem {
        let episode = queue.episodes.first { $0.url == row.episode.url.absoluteString }
        return MediaItem(
            title: episode?.title ?? row.episode.title,
            url: row.episode.url,
            thumbnailURL: row.episode.still ?? show.cover
        )
    }

    private var queue: ShowQueue {
        Shows.queue(show, seasons: seasons, source: store.open?.id.uuidString ?? "")
    }

    private func play(_ row: Row) {
        ShowQueues.shared.offer(queue)
        PlaybackSession.shared.playWhenDismissed(item(row))
        dismiss()
    }
}
