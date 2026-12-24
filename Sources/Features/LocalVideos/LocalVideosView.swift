import AVFoundation
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Internal Storage: the videos the Photos library holds, by album.
///
/// Two things Android has here are missing for good: Photos lets nobody rename a
/// video, and there is no path to show, only an identifier.
struct LocalVideosView: View {
    @StateObject private var model = LocalVideosModel()
    @ObservedObject private var panuraCast = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared
    /// Watched only to re-read the photo authorization on return from Settings.
    @Environment(\.scenePhase) private var scenePhase

    @State private var pickingFile = false
    @State private var pickingVideo = false
    /// A picked video is copied out of the picker's own folder before it can be
    /// played, and a film takes a moment.
    @State private var preparing = false
    @State private var playIndex = 0
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var info: LocalVideoAsset?
    @State private var showAlbums = false
    @State private var shareURLs: [URL] = []
    @State private var showShare = false
    /// Videos waiting on "here or on the TV?".
    @State private var asking: Request?
    @State private var toast: String?

    @AppStorage("mark_last_played") private var markLastPlayed = true
    @AppStorage("show_extension") private var showExtension = true
    /// Read once per appearance rather than per cell: it only changes when this
    /// screen starts playback, and that covers the screen.
    @State private var lastPlayedID: String?

    private struct Request: Identifiable {
        let id = UUID()
        let videos: [LocalVideoAsset]
    }

    private let gridColumns = [GridItem(.adaptive(minimum: 150), spacing: 12)]
    private let listColumns = [GridItem(.flexible())]

    /// There is nothing to search or sort until the library is readable.
    private var readable: Bool {
        switch model.state {
        case .empty, .loaded: return true
        default: return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AppHeader(title: "Internal Storage") { AppMenu(options: options) }
            FloatingPage {
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
            } over: {
                status
            } bar: {
                if selecting { selectionBar } else { bar }
            }
        }
        .toast($toast, foot: BarMetrics.space + 24)
        .pageBackdrop()
        .task {
            lastPlayedID = LocalVideosModel.lastPlayedID
            await model.load()
        }
        // Coming back from Settings is the only way the answer changes, and iOS
        // does not say that it did.
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task { await model.recheckAccess() }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: Self.pickableTypes) {
            play(pickedFile: $0)
        }
        .sheet(isPresented: $pickingVideo) {
            VideoPicker { provider in
                preparing = true
                PickedVideo.play(provider) { _ in preparing = false }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showShare) { ShareSheet(items: shareURLs) }
        .floatingPanel(item: $info) { VideoInfoPanel(item: $0, size: model.fileSize(for: $0)) }
        .floatingPanel(isPresented: $showAlbums) { AlbumsPanel(model: model, onPick: show) }
        .floatingPanel(item: $asking) { request in
            WherePanel(
                note: request.videos.count == 1
                    ? request.videos[0].displayTitle(showExtension: showExtension)
                    : "\(request.videos.count) videos",
                tv: tvName ?? "TV",
                busy: panuraCast.isCasting || chromecast.isCasting,
                onTV: {
                    endSelection()
                    cast(request.videos)
                },
                onQueue: {
                    endSelection()
                    queue(request.videos)
                },
                onPhone: {
                    endSelection()
                    playHere(request.videos)
                }
            )
        }
    }

    private var options: [PageOption] {
        var options = [PageOption]()
        if readable, !model.visible.isEmpty, !selecting {
            options.append(PageOption(title: "Select", icon: "checkmark.circle") { selecting = true })
        }
        options.append(PageOption(title: "Storage settings", icon: "slider.horizontal.3") {
            Shell.shared.open(.settings(.localVideos))
        })
        return options
    }

    // MARK: the page

    @ViewBuilder
    private var page: some View {
        switch model.state {
        case .loading:
            LoadingNote(text: "Reading your videos…")
        case .needsPermission:
            VideoAccessNote(
                asked: false, preparing: preparing,
                onAllow: { Task { await model.requestAccess() } },
                onPickVideo: { pickingVideo = true }, onPickFile: { pickingFile = true }
            )
        case .permissionDenied:
            VideoAccessNote(
                asked: true, preparing: preparing,
                onAllow: {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                },
                onPickVideo: { pickingVideo = true }, onPickFile: { pickingFile = true }
            )
        case .empty, .loaded:
            library
        }
    }

    private var library: some View {
        VStack(spacing: 0) {
            controls
            if model.visible.isEmpty {
                VStack(spacing: 0) {
                    if model.limitedAccess { limitedNote.padding(.horizontal, 16) }
                    EmptyNote(icon: "film", title: emptyTitle, text: emptyMessage)
                }
            } else {
                ScrollView {
                    if model.limitedAccess { limitedNote.padding(.horizontal, 16) }
                    // One grid for both: a list is a grid of one column, and it
                    // keeps its place across a switch.
                    LazyVGrid(
                        columns: model.layout == .grid ? gridColumns : listColumns,
                        spacing: model.layout == .grid ? 14 : 8
                    ) {
                        ForEach(Array(model.visible.enumerated()), id: \.element.id) { index, item in
                            cell(item, at: index)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    FloatingListEnd()
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
    }

    /// Which album, and how it is listed.
    private var controls: some View {
        HStack(spacing: 8) {
            Button { showAlbums = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PanuraTheme.accent)
                    Text(model.album?.title ?? "All videos")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .lineLimit(1)
                    Text(shortCount(model.visible.count))
                        .font(.caption2.weight(.semibold))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .padding(.horizontal, 12)
                .frame(height: GlassShape.controlSize)
                .buttonGlass(GlassShape.control)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Albums, \(model.album?.title ?? "All videos")")
            Spacer(minLength: 0)
            GlassGlyph(
                icon: model.layout.next.icon,
                label: model.layout == .grid ? "Show as a list" : "Show as a grid"
            ) { model.layout = model.layout.next }
            Menu {
                Picker("Sort", selection: $model.sort) {
                    ForEach(LocalVideosModel.SortOrder.allCases) { order in
                        Label(order.rawValue, systemImage: order.icon).tag(order)
                    }
                }
            } label: {
                GlassGlyphFace(icon: "arrow.up.arrow.down")
            }
            .accessibilityLabel("Sort")
            GlassGlyph(icon: "checkmark.circle", label: "Select", selected: selecting) {
                if selecting { endSelection() } else { selecting = true }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// Whenever access is limited: iOS asks which videos only once, and the other
    /// way back to that choice is deep in Settings.
    private var limitedNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "checklist").foregroundStyle(PanuraTheme.accent)
            Text("Panura can see only the videos you chose.")
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Select more") { presentLimitedPicker() }
                .fontWeight(.semibold)
                .foregroundStyle(PanuraTheme.accent)
        }
        .font(.footnote)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCard()
        .padding(.top, 4)
    }

    private var searching: Bool { !model.search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// A search that matched nothing reads very differently from a library with
    /// no videos in it, and from a choice with none in it, which Photos will not
    /// tell apart.
    private var emptyTitle: String {
        if searching { return "No matches" }
        if model.album != nil { return "Empty album" }
        return model.limitedAccess ? "No videos selected" : "No videos"
    }

    private var emptyMessage: String {
        if searching { return "Nothing here is called that." }
        if model.album != nil { return "This album has no videos in it." }
        return model.limitedAccess
            ? "Panura can only see the videos you chose. Select more, or allow access to all of them."
            : "Videos in your library will show up here."
    }

    // MARK: the bar

    private var bar: some View {
        FloatingControls(home: model.album == nil, onBack: back) {
            if readable {
                FloatingField(text: $model.search, prompt: "Search videos")
            } else {
                Spacer(minLength: 0)
            }
        } end: {
            FloatingSeat {
                FloatingBarButton(icon: "folder.badge.plus", label: "Open a file") { pickingFile = true }
            }
        }
    }

    private func back() {
        if model.album != nil { show(nil) } else { Shell.shared.open(.home) }
    }

    private func show(_ album: VideoAlbum?) {
        model.album = album
        endSelection()
        Task { await model.reload() }
    }

    /// In the bar's place while videos are being picked. Its buttons fade while
    /// nothing is, rather than come and go.
    private var selectionBar: some View {
        let picked = selected()
        let all = model.visible
        let everything = !all.isEmpty && picked.count == all.count
        return GlassRow {
            FloatingSeat { FloatingBarButton(icon: "xmark", label: "Stop selecting", action: endSelection) }
            HStack(spacing: 0) {
                Text(picked.isEmpty ? "Select videos" : "\(picked.count) selected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PanuraTheme.onSurface)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
                FieldGlyph(
                    icon: everything ? "checkmark.circle.fill" : "checkmark.circle",
                    label: everything ? "Select none" : "Select all",
                    tint: everything ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant
                ) { selection = everything ? [] : Set(all.map(\.id)) }
                Group {
                    FieldGlyph(icon: "square.and.arrow.up", label: "Share", tint: PanuraTheme.onSurface) {
                        share(picked)
                    }
                    FieldGlyph(icon: "trash", label: "Delete", tint: PanuraTheme.error) {
                        Task { await delete(picked) }
                    }
                }
                .disabled(picked.isEmpty)
                .opacity(picked.isEmpty ? 0.4 : 1)
            }
            .padding(.trailing, 6)
            .frame(height: BarMetrics.height)
            .floatingGlass(Capsule())
            FloatingAccentSeat(
                icon: "play.fill", label: picked.count > 1 ? "Play \(picked.count) videos" : "Play"
            ) { playSelection(picked) }
            .disabled(picked.isEmpty)
            .opacity(picked.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    /// A video on its way, or why it is not: getting one out of the library can
    /// mean fetching it from iCloud, and a tap that seems to do nothing looks
    /// like one that was missed.
    @ViewBuilder
    private var status: some View {
        if let name = model.preparing {
            statusPill {
                ProgressView().controlSize(.small)
                Text("Opening \(name)").lineLimit(1)
            }
        } else if let error = model.error {
            statusPill {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PanuraTheme.error)
                Text(error).lineLimit(3)
                FieldGlyph(icon: "xmark", label: "Dismiss") { model.error = nil }
            }
        }
    }

    private func statusPill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) { content() }
            .font(.footnote)
            .foregroundStyle(PanuraTheme.onSurface)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .floatingGlass(GlassShape.round(18))
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
    }

    // MARK: one video

    private func cell(_ item: LocalVideoAsset, at index: Int) -> some View {
        let lastPlayed = markLastPlayed && lastPlayedID == item.id
        let title = item.displayTitle(showExtension: showExtension)
        return Group {
            if model.layout == .grid {
                VideoCell(
                    item: item, title: title, selected: selection.contains(item.id), selecting: selecting,
                    lastPlayed: lastPlayed
                )
            } else {
                VideoRow(
                    item: item, title: title, size: model.sizes[item.id],
                    selected: selection.contains(item.id), selecting: selecting, lastPlayed: lastPlayed
                )
                // Only for rows that get drawn, and only once each.
                .task { model.loadSize(for: item) }
            }
        }
        .contentShape([.interaction, .contextMenuPreview], GlassShape.card)
        .onTapGesture {
            if selecting {
                toggle(item)
            } else if tvConnected {
                asking = Request(videos: [item])
            } else {
                play(item, at: index)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        // Holding a video selects it on Android; on iOS that gesture is this
        // menu's, so selecting is one of the things in it.
        .contextMenu {
            Button { castOrAsk([item]) } label: {
                Label(tvName.map { "Play on " + $0 } ?? "Play on TV", systemImage: "tv")
            }
            Button {
                selecting = true
                toggle(item)
            } label: { Label("Select", systemImage: "checkmark.circle") }
            // The identifier and not a path: Photos hands out paths that stop
            // working, and an iCloud video may have no file until it is played.
            Button {
                BrowsingStore.shared.addWatchLater(url: item.id, title: item.title, isLocal: true)
                toast = "Added to Watch Later"
            } label: { Label("Watch Later", systemImage: "clock") }
            Button { info = item } label: { Label("Info", systemImage: "info.circle") }
            Button { share([item]) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            Button(role: .destructive) {
                Task { await delete([item]) }
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: actions

    private func selected() -> [LocalVideoAsset] {
        model.visible.filter { selection.contains($0.id) }
    }

    /// Also whenever the list changes under it: ids from the album just left mean
    /// nothing in the next.
    private func endSelection() {
        selecting = false
        selection.removeAll()
    }

    private func toggle(_ item: LocalVideoAsset) {
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    private func share(_ items: [LocalVideoAsset]) {
        Task {
            var urls: [URL] = []
            for item in items {
                if let url = await model.resolveURL(for: item) { urls.append(url) }
            }
            guard !urls.isEmpty else { return }
            shareURLs = urls
            showShare = true
        }
    }

    private func delete(_ items: [LocalVideoAsset]) async {
        guard !items.isEmpty else { return }
        let removed = await model.delete(items)
        if removed {
            selection.removeAll()
            selecting = false
            await model.reload()
        }
    }

    /// Playlist over what is on screen, so the player's next/previous walks the
    /// same order the grid is in — including the search and sort in force.
    /// URLs resolve lazily; only the item being played is resolved.
    private func localPlaylist() -> PlayerPlaylist? {
        let items = model.visible
        guard items.count > 1 else { return nil }
        return PlayerPlaylist(count: items.count, startIndex: playIndex) { i in
            guard i >= 0, i < items.count,
                  let url = await model.resolveURL(for: items[i]) else { return nil }
            return MediaItem(title: items[i].title, url: url, isLocal: true)
        } row: { i in
            guard i >= 0, i < items.count else { return PlayerPlaylist.Row(title: "") }
            return PlayerPlaylist.Row(
                title: items[i].title, duration: items[i].durationLabel, image: items[i].thumbnail
            )
        }
    }

    /// Named, because "Play on VU TV" is a different promise from "Play on TV".
    private var tvName: String? {
        if panuraCast.isTVConnected, !panuraCast.connectedTVName.isEmpty {
            return panuraCast.connectedTVName
        }
        return chromecast.connectedDeviceName
    }

    private var tvConnected: Bool { panuraCast.isTVConnected || chromecast.isConnected }

    /// With a TV connected the question is worth asking: a selection is as often
    /// something to line up for it as something to watch here.
    private func playSelection(_ picked: [LocalVideoAsset]) {
        guard !picked.isEmpty else { return }
        if tvConnected {
            asking = Request(videos: picked)
        } else {
            endSelection()
            playHere(picked)
        }
    }

    private func playHere(_ videos: [LocalVideoAsset]) {
        guard let first = videos.first,
              let index = model.visible.firstIndex(where: { $0.id == first.id }) else { return }
        play(first, at: index)
    }

    /// From a video's own menu, where the TV was already asked for. The question
    /// is only worth it when something is there to lose.
    private func castOrAsk(_ videos: [LocalVideoAsset]) {
        if !tvConnected {
            CastPicker.shared.open()
        } else if panuraCast.isCasting || chromecast.isCasting {
            asking = Request(videos: videos)
        } else {
            cast(videos)
        }
    }

    /// Hands videos to `CastFlow`, which has everything from here to a picture on
    /// the TV. They are served from this phone, so they play for as long as it
    /// stays on the network.
    private func cast(_ videos: [LocalVideoAsset]) {
        CastFlow.shared.replace(with: videos.map(queueItem))
    }

    private func queue(_ videos: [LocalVideoAsset]) {
        CastFlow.shared.enqueue(videos.map(queueItem))
        toast = videos.count == 1 ? "Added to the queue" : "\(videos.count) added to the queue"
    }

    private func queueItem(_ video: LocalVideoAsset) -> CastQueueItem {
        CastQueueItem(
            id: video.id,
            title: video.displayTitle(showExtension: showExtension),
            payload: .photo(localIdentifier: video.id),
            posterImage: video.thumbnail
        )
    }

    private func play(_ video: LocalVideoAsset, at index: Int) {
        Task {
            guard let url = await model.resolveURL(for: video) else { return }
            // Here rather than in resolveURL, which also runs for Share.
            LocalVideosModel.lastPlayedID = video.id
            lastPlayedID = video.id
            playIndex = index
            PlaybackSession.shared.play(
                MediaItem(title: video.title, url: url, isLocal: true), playlist: localPlaylist()
            )
        }
    }

    // MARK: pickers

    private func presentLimitedPicker() {
        guard let controller = Self.topViewController() else { return }
        Task { await model.selectMoreVideos(from: controller) }
    }

    /// The frontmost controller, for the one Photos call that is UIKit-only.
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// Plays one file the user pointed at, without any library permission.
    ///
    /// `startAccessingSecurityScopedResource` is started and deliberately
    /// never balanced. The player outlives this screen — it is a cover
    /// presented by the root view, and it may hand the file to VLCKit, to
    /// AVFoundation, or to the cast server — so stopping access at any point
    /// this view can see would pull the file out from under whatever is
    /// reading it. The scope is released when the process ends, which for a
    /// one-shot pick is the right lifetime.
    private func play(pickedFile result: Result<URL, Error>) {
        // One URL, not an array: `fileImporter` without
        // `allowsMultipleSelection` is the single-file overload.
        guard case let .success(url) = result else { return }
        _ = url.startAccessingSecurityScopedResource()
        PlaybackSession.shared.play(
            MediaItem(
                title: url.deletingPathExtension().lastPathComponent,
                url: url,
                isLocal: true
            )
        )
    }

    /// What the file picker will show.
    ///
    /// `audiovisualContent` is the parent of every registered video type, but
    /// Matroska, AVI and MPEG-TS are not registered on iOS at all — and those
    /// are exactly the files somebody sideloads to a player that claims to
    /// open anything. Derived from the extension instead, and anything that
    /// does not resolve is simply dropped.
    private static let pickableTypes: [UTType] = {
        var types: [UTType] = [.audiovisualContent, .movie, .video, .mpeg4Movie]
        types += ["mkv", "avi", "ts", "flv", "m2ts", "webm", "ogv", "wmv"]
            .compactMap { UTType(filenameExtension: $0) }
        return types
    }()
}
