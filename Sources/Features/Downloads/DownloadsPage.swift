import SwiftUI

/// Saved Videos: what they take up, then a card for each, with its search at
/// the bottom.
struct DownloadsPage: View {
    @ObservedObject private var store = DownloadStore.shared
    @ObservedObject private var shell = Shell.shared
    @State private var query = ""
    @State private var expired: DownloadEntry?
    @State private var renaming: DownloadEntry?
    @State private var deleting: DownloadEntry?
    @State private var cancelling = false

    private var shown: [DownloadEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.entries }
        return store.entries.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        InnerPage(title: "Saved Videos") {
            FloatingPage {
                if store.entries.isEmpty {
                    EmptyNote(
                        icon: "film", title: "No saved videos yet",
                        text: "Save a video from a page and it waits here, ready offline."
                    )
                } else {
                    list
                }
            } bar: {
                // The search is there when there is something to search; the way
                // out always.
                FloatingControls(home: shell.homeUnderSection, onBack: { shell.closeSaved() }) {
                    if store.entries.isEmpty {
                        Spacer(minLength: 0)
                    } else {
                        FloatingField(text: $query, prompt: "Search saved videos")
                    }
                }
            }
        }
        .floatingPanel(item: $expired) { entry in
            FloatingAlert(
                title: "Link expired",
                text: "The site's link to this video has expired or is no longer valid, so it can't continue. Open the page and tap Save on the same video again. If it's the same video, it continues where it stopped; if not, it starts fresh."
            ) {
                AlertButton("Cancel")
                AlertButton("Open page", main: true) { shell.browse(entry.pageURL) }
            }
        }
        .floatingPanel(item: $renaming) { RenamePanel(entry: $0) }
        .floatingPanel(item: $deleting) { DeleteSavedAlert(entry: $0) }
        .floatingPanel(isPresented: $cancelling) {
            FloatingAlert(
                title: "Stop saving?",
                text: "Every video still being saved is stopped and removed. Finished ones are kept."
            ) {
                AlertButton("Keep saving")
                AlertButton("Stop all", icon: "xmark", danger: true) { store.cancelAllActive() }
            }
        }
    }

    // MARK: list

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                usageLine
                ForEach(shown) { entry in
                    DownloadRow(
                        entry: entry,
                        onTap: { tap(entry) },
                        onRename: { renaming = entry },
                        onDelete: { deleting = entry }
                    )
                }
                if shown.isEmpty {
                    Text("No results for “\(query)”")
                        .font(.subheadline)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .padding(.top, 48)
                }
                FloatingListEnd()
            }
            .padding(.horizontal, 16)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// How much the saved videos take, and how many are still going.
    private var usageLine: some View {
        let active = store.entries.filter { $0.status != .complete }.count
        return HStack(spacing: 8) {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 12, weight: .medium))
            Text(StreamProbe.formatSize(store.storageUsedBytes) + " used" + (active > 0 ? " · \(active) active" : ""))
                .font(.footnote.weight(.medium))
            Spacer(minLength: 0)
            if active > 0 {
                Button("Stop all") { cancelling = true }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PanuraTheme.accent)
            }
        }
        .foregroundStyle(PanuraTheme.onSurfaceVariant)
        .padding(.horizontal, 4)
        .frame(minHeight: 32)
    }

    private func tap(_ entry: DownloadEntry) {
        switch entry.status {
        case .complete:
            if let item = entry.mediaItem { PlaybackSession.shared.play(item) }
        case .expired:
            expired = entry
        default:
            break
        }
    }
}

extension DownloadEntry {
    private static let videoExtensions: Set<String> = [
        "ts", "mp4", "mkv", "webm", "m3u8", "mpd", "m4s", "avi", "mov", "flv",
    ]

    /// Without the ending of a file's name.
    var shownTitle: String {
        guard let dot = title.lastIndex(of: "."), dot != title.startIndex,
              Self.videoExtensions.contains(title[title.index(after: dot)...].lowercased())
        else { return title }
        return String(title[..<dot])
    }

    /// The page's picture is on the web, and these are for when that is away: then
    /// one of the video itself.
    var picture: HomePosterCard.Picture {
        var pictures = [HomePosterCard.Picture.web(poster, posterAlt)].compactMap { $0 }
        if let playableURL { pictures.append(.video(playableURL)) }
        return .first(pictures)
    }

    /// What the player opens, once the video is whole.
    var mediaItem: MediaItem? {
        guard status == .complete, let url = playableURL else { return nil }
        var item = MediaItem(title: title, url: url, isLocal: true)
        item.contentType = isHLS ? "hls" : nil
        item.thumbnailURL = poster.flatMap(URL.init(string:))
        item.thumbnailAlternateURL = posterAlt.flatMap(URL.init(string:))
        if let path = subtitlePath {
            item.subtitles = [SubtitleTrack(
                url: DownloadStore.root.appendingPathComponent(path),
                label: subtitleLabel ?? "Subtitles",
                language: subtitleLanguage ?? ""
            )]
        }
        return item
    }
}

/// Asked before a saved video goes, on its page and on Home.
struct DeleteSavedAlert: View {
    let entry: DownloadEntry

    var body: some View {
        FloatingAlert(
            title: "Delete video?",
            text: "The saved copy is removed from this device. The page it came from is not affected."
        ) {
            AlertButton("Cancel")
            AlertButton("Delete", icon: "trash", danger: true) { DownloadStore.shared.delete(entry.id) }
        }
    }
}

/// A new name for a saved video.
private struct RenamePanel: View {
    @Environment(\.closePanel) private var close
    let entry: DownloadEntry
    @State private var title: String

    init(entry: DownloadEntry) {
        self.entry = entry
        _title = State(initialValue: entry.title)
    }

    private var named: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        FloatingPanel(title: "Rename") {
            PanelField(label: "Name", text: $title, prompt: entry.title, onSubmit: save)
            PanelButton(text: "Save", icon: "checkmark", enabled: named, action: save)
                .padding(.top, 6)
        }
    }

    private func save() {
        guard named else { return }
        close { DownloadStore.shared.rename(entry.id, to: title) }
    }
}

// MARK: - one card

private struct DownloadRow: View {
    let entry: DownloadEntry
    let onTap: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @ObservedObject private var store = DownloadStore.shared
    /// Where a stopped row stopped, read from disk: it has no live progress.
    @State private var disk: (done: Int64, total: Int64)?

    private var stopped: Bool { [.paused, .failed, .expired].contains(entry.status) }
    private var running: Bool { entry.status == .downloading || entry.status == .queued }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PosterThumb(
                    url: entry.poster.flatMap(URL.init(string:)),
                    alternate: entry.posterAlt.flatMap(URL.init(string:)),
                    fallback: entry.status == .failed ? "exclamationmark.triangle" : "film",
                    width: 120, height: 68, corner: 10
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.shownTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .foregroundStyle(PanuraTheme.onSurface)
                    if !metaLine1.isEmpty {
                        Text(metaLine1)
                            .font(.caption2)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                    Text(metaLine2)
                        .font(.caption2)
                        .foregroundStyle(entry.status == .failed ? PanuraTheme.error : PanuraTheme.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                inlineControl
                menu
            }
            .padding(12)

            if running || (stopped && (disk?.total ?? 0) > 0) {
                progressBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
        }
        .glassCard()
        .contentShape(GlassShape.card)
        .onTapGesture(perform: onTap)
        .task(id: entry.status) {
            disk = stopped ? store.diskProgress(entry) : nil
        }
    }

    // MARK: facts

    /// Resolution and length, as far as they are known.
    private var metaLine1: String {
        var parts: [String] = []
        if let res = entry.resolution, !res.isEmpty { parts.append(res) }
        if entry.durationSeconds > 0 { parts.append(Self.clock(entry.durationSeconds)) }
        // Which audio, so two saves of one page can be told apart.
        if let audio = entry.audioLabel, !audio.isEmpty { parts.append(audio) }
        return parts.joined(separator: " · ")
    }

    /// Size and date once it is saved; how far along while it is not.
    private var metaLine2: String {
        switch entry.status {
        case .complete:
            var parts: [String] = []
            if entry.sizeBytes > 0 { parts.append(StreamProbe.formatSize(entry.sizeBytes)) }
            if let at = entry.completedAt { parts.append(at.formatted(.dateTime.month(.abbreviated).day())) }
            return parts.joined(separator: " · ")
        case .downloading, .queued:
            return progressText(done: entry.done, total: entry.total) ?? "Saving…"
        case .paused:
            return "Paused" + (stoppedAt.map { " · " + $0 } ?? "")
        case .failed:
            return "Stopped" + (stoppedAt.map { " · " + $0 } ?? "")
        case .expired:
            return "Link expired · tap to fix"
        }
    }

    private var stoppedAt: String? {
        guard let disk, disk.total > 0 else { return nil }
        if entry.isHLS {
            return "\(Int(disk.done * 100 / disk.total))% · \(disk.done) / \(disk.total) parts"
        }
        return "\(Int(disk.done * 100 / disk.total))% · \(StreamProbe.formatSize(max(0, disk.total - disk.done))) left"
    }

    private func progressText(done: Int64, total: Int64) -> String? {
        guard total > 0 else { return nil }
        if entry.isHLS { return "\(done) / \(total) parts" }
        return "\(Int(done * 100 / total))% · \(StreamProbe.formatSize(done)) / \(StreamProbe.formatSize(total))"
    }

    @ViewBuilder
    private var progressBar: some View {
        if running, entry.total <= 0 {
            ProgressView().progressViewStyle(.linear).tint(PanuraTheme.accent)
        } else if running {
            ProgressView(value: entry.progress).tint(PanuraTheme.accent)
        } else if let disk, disk.total > 0 {
            ProgressView(value: Double(disk.done), total: Double(disk.total))
                .tint(PanuraTheme.onSurfaceVariant)
        }
    }

    // MARK: controls

    /// Pause, resume, retry or a fresh link.
    @ViewBuilder
    private var inlineControl: some View {
        switch entry.status {
        case .downloading, .queued:
            control("pause.fill", "Pause") { store.pause(entry.id) }
        case .paused:
            control("play.fill", "Resume") { store.resume(entry.id) }
        case .failed:
            control("arrow.clockwise", "Retry") { store.resume(entry.id) }
        case .expired:
            control("safari", "Get a fresh link") { onTap() }
        case .complete:
            EmptyView()
        }
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(PanuraTheme.accent)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var menu: some View {
        Menu {
            // No Share: a saved copy stays in the app, which is what the review notes
            // promise. (Android shares; on iOS it would also have been single files only.)
            if entry.status == .complete {
                Button(action: onRename) { Label("Rename", systemImage: "pencil") }
            }
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(width: 36, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    // MARK: formatting

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
