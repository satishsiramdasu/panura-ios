import SwiftUI

/// Two rows on Home. What has been played: unfinished, or finished. And what was
/// kept to watch: put aside for later, or saved on the phone. The whole lists are
/// on the Library's page and the saved videos' own.
///
/// Every visit to Home starts each row at its first list with something in it.
struct WatchSection: View {
    /// What stands on Home's bar.
    let onBar: CGFloat
    /// Asks before a card with a place in it goes.
    let onRemove: (ResumeEntry) -> Void
    /// Asks before a saved video goes.
    let onDelete: (DownloadEntry) -> Void
    let onSay: (String) -> Void

    /// Cards in the row. The rest are behind Show all.
    private static let most = 20

    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var downloads = DownloadStore.shared
    // What `isInFront` is read from.
    @ObservedObject private var shell = Shell.shared
    @ObservedObject private var picker = CastPicker.shared
    @ObservedObject private var playback = PlaybackSession.shared
    @Environment(\.scenePhase) private var phase
    /// The ones somebody went to on this visit.
    @State private var picked: LibraryTab?
    @State private var pickedKept: KeptList?
    /// The one being checked, before it opens.
    @State private var opening: String?

    private var isInFront: Bool {
        PageLevel.front == .section(.home) && playback.presented == nil && phase != .background
    }

    /// The rest are still on their way, on the page that shows how far.
    private var saved: [DownloadEntry] { downloads.entries.filter { $0.status == .complete } }

    var body: some View {
        let tabs = LibraryTab.watched
        // Always there, to be told of a visit with nothing in any list yet.
        VStack(alignment: .leading, spacing: 0) {
            if let tab = LibraryTab.onHome(picked: picked, count: store.count) {
                names(
                    ["Continue Watching", LibraryTab.history.label],
                    // What is still to be watched. History only grows.
                    counts: [store.count(of: .watching), 0],
                    selected: tabs.firstIndex(of: tab) ?? 0,
                    onShowAll: store.count(of: tab) == 0 ? nil : { Shell.shared.open(.library(tab)) }
                ) { picked = tabs[$0] }
                Group {
                    if store.count(of: tab) == 0 {
                        note(tab)
                    } else {
                        HomeRow { cards(tab) }.id(tab)
                    }
                }
                .swipesTabsPastRow(tabs.firstIndex(of: tab) ?? 0, of: tabs.count, extra: onBar) { picked = tabs[$0] }
                .padding(.bottom, HomeView.sectionGap)
            }
            kept
        }
        .onChange(of: isInFront) {
            guard $0 else { return }
            picked = nil
            pickedKept = nil
        }
    }

    @ViewBuilder
    private var kept: some View {
        let saved = self.saved
        let lists = KeptList.filled(later: store.watchLater.count, saved: saved.count)
        // One that empties is not held on to.
        if let list = pickedKept.flatMap({ lists.contains($0) ? $0 : nil }) ?? lists.first {
            let place = lists.firstIndex(of: list) ?? 0
            if lists.count == 1 {
                SectionTitle(title: list.rawValue) { showAll(list) }
            } else {
                names(
                    lists.map(\.rawValue), counts: [store.watchLater.count, saved.count],
                    selected: place, onShowAll: { showAll(list) }
                ) { pickedKept = lists[$0] }
            }
            HomeRow {
                if list == .later {
                    ForEach(store.watchLater.prefix(Self.most)) { card($0) }
                } else {
                    ForEach(saved.prefix(Self.most)) { card($0) }
                }
            }
            .id(list)
            .swipesTabsPastRow(place, of: lists.count, extra: onBar) { pickedKept = lists[$0] }
            .padding(.bottom, HomeView.sectionGap)
        }
    }

    private func showAll(_ list: KeptList) {
        switch list {
        case .later: Shell.shared.open(.library(.later))
        case .saved: Shell.shared.open(.saved)
        }
    }

    // MARK: two names

    /// Where a section has its title. A count of nothing is not shown.
    private func names(
        _ labels: [String], counts: [Int], selected: Int,
        onShowAll: (() -> Void)?, onPick: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                ForEach(labels.indices, id: \.self) { index in
                    name(labels[index], count: counts[index], isOn: index == selected) { onPick(index) }
                }
            }
            // The first name starts where the cards do.
            .padding(.leading, -7)
            Spacer(minLength: 0)
            if let onShowAll { ShowAllButton(action: onShowAll) }
        }
        .frame(minHeight: 30)
        .padding(.horizontal, 16)
    }

    private func name(_ label: String, count: Int, isOn: Bool, onPick: @escaping () -> Void) -> some View {
        Button(action: onPick) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(label)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(isOn ? PanuraTheme.onSurface : PanuraTheme.onSurfaceVariant)
                if count > 0 {
                    Text(shortCount(count))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.vertical, 7)
            .overlay(alignment: .bottom) {
                if isOn { Capsule().fill(PanuraTheme.accent).frame(height: 2.5) }
            }
            .padding(.horizontal, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isHeader, .isSelected] : .isHeader)
    }

    // MARK: the cards

    @ViewBuilder
    private func cards(_ tab: LibraryTab) -> some View {
        if tab == .history {
            ForEach(store.watchedLog.prefix(Self.most)) { card($0) }
        } else {
            ForEach(store.continueWatching) { card($0) }
        }
    }

    private func card(_ entry: ResumeEntry) -> some View {
        HomePosterCard(
            key: entry.url,
            title: entry.title,
            picture: entry.picture,
            fallback: entry.isLocal ? "film" : "link",
            chip: entry.isUpNext ? "Next episode" : entry.timeLeftLabel,
            progress: entry.progress,
            busy: opening == entry.url,
            expired: entry.isExpired
        )
        .overlay { if entry.isExpired { expiredMenu(entry) } }
        .onTapGesture { if !entry.isExpired { resume(entry) } }
        .contextMenu { remove { onRemove(entry) } }
    }

    private func card(_ entry: SiteEntry) -> some View {
        let isVideo = entry.isLocal == true || entry.stream != nil
        return HomePosterCard(
            key: entry.url,
            title: entry.title,
            picture: entry.isLocal == true ? .library(entry.url) : .web(entry.poster, entry.posterAlt),
            fallback: isVideo ? "film" : "globe",
            busy: opening == entry.url
        )
        .onTapGesture { open(entry) }
        .contextMenu { remove { store.removeWatchLater(url: entry.url) } }
    }

    private func card(_ entry: WatchedEntry) -> some View {
        HomePosterCard(
            key: entry.url,
            title: entry.title,
            picture: entry.picture,
            fallback: entry.isLocal ? "film" : "globe",
            busy: opening == entry.url,
            expired: entry.isExpired
        )
        .onTapGesture { open(entry) }
        .contextMenu { remove { store.unmarkWatched(entry.url) } }
    }

    private func card(_ entry: DownloadEntry) -> some View {
        HomePosterCard(
            key: entry.id.uuidString,
            title: entry.shownTitle,
            picture: entry.picture,
            fallback: "film"
        )
        .onTapGesture { if let item = entry.mediaItem { PlaybackSession.shared.play(item) } }
        .contextMenu {
            Button(role: .destructive) { onDelete(entry) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func remove(_ action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) { Label("Remove", systemImage: "trash") }
    }

    /// For a card whose link has gone: a tap offers the page it came from.
    private func expiredMenu(_ entry: ResumeEntry) -> some View {
        Menu {
            Section("This link has expired. The page it came from may still work.") {
                if let page = entry.sourcePage {
                    Button { Shell.shared.browse(page.absoluteString) } label: {
                        Label("Visit website", systemImage: "safari")
                    }
                }
                Button(role: .destructive) { store.removeCard(entry) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(entry.title + ", link expired")
    }

    /// What belongs in a list with nothing in it, as tall as a row of cards:
    /// nothing under it moves.
    private func note(_ tab: LibraryTab) -> some View {
        Text(
            tab == .history
                ? "Videos you watch to the end are listed here."
                : "Videos you stop part-way through wait here."
        )
            .font(.caption)
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glass(GlassShape.card)
            .padding(.horizontal, 16)
            .frame(height: 126)
            .padding(.top, 10)
    }

    // MARK: opening one

    /// Checked first: links found days ago are signed and die, and a card that
    /// says so says more than a player that fails.
    private func check(_ item: MediaItem, as key: String, seconds: Double = 0, onGone: @escaping () -> Void) {
        guard opening == nil else { return }
        opening = key
        Task {
            let found = await BrowsingStore.playable(item, seconds: seconds)
            opening = nil
            if let found {
                PlaybackSession.shared.play(found)
            } else if LocalVideosModel.isLibrary(item) {
                // Kept as it is: iCloud may only be out of reach.
                onSay("Couldn't open that video. It may be deleted, or still in iCloud.")
            } else {
                onGone()
                onSay("That link has expired.")
            }
        }
    }

    private func resume(_ entry: ResumeEntry) {
        check(entry.mediaItem, as: entry.url, seconds: entry.duration) { store.markExpired(url: entry.url) }
    }

    private func open(_ entry: WatchedEntry) {
        if entry.isExpired {
            if let site = entry.site { Shell.shared.browse(site) }
            return
        }
        check(entry.mediaItem, as: entry.url) { store.markWatchedExpired(url: entry.url) }
    }

    private func open(_ entry: SiteEntry) {
        if let film = entry.stream {
            PlaybackSession.shared.play(film)
            return
        }
        guard entry.isLocal == true else {
            // The page, so its stream is found again.
            Shell.shared.browse(entry.url)
            return
        }
        guard opening == nil else { return }
        opening = entry.url
        Task {
            defer { opening = nil }
            guard let url = await LocalVideosModel.resolveURL(localIdentifier: entry.url) else {
                onSay("Couldn't open that video. It may still be in iCloud.")
                return
            }
            PlaybackSession.shared.play(.library(entry.url, title: entry.title, url: url))
        }
    }
}
