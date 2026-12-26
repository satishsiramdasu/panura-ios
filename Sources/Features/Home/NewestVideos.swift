import Photos
import SwiftUI

/// The newest videos in the photo library, for Home.
@MainActor
private final class NewestVideos: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    enum Access { case unasked, allowed, refused }

    private nonisolated static let most = 12

    @Published private(set) var access: Access = .unasked
    @Published private(set) var videos: [LocalVideoAsset] = []
    private var watching = false

    func refresh() {
        #if DEBUG
        if ScreenshotMode.isListing {
            access = .allowed
            videos = ScreenshotMode.library
            return
        }
        #endif
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined: access = .unasked
        case .authorized, .limited:
            access = .allowed
            if !watching {
                watching = true
                PHPhotoLibrary.shared().register(self)
            }
            Task { await load() }
        default: access = .refused
        }
    }

    func ask() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        refresh()
    }

    private func load() async {
        let found = await Task.detached(priority: .userInitiated) { () -> [LocalVideoAsset] in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            // A few more than are shown: some may be waiting to be resumed.
            options.fetchLimit = Self.most * 2
            var list: [LocalVideoAsset] = []
            PHAsset.fetchAssets(with: .video, options: options).enumerateObjects { asset, _, _ in
                let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "Video"
                list.append(LocalVideoAsset(id: asset.localIdentifier, title: name, asset: asset))
            }
            return list
        }.value
        if videos.map(\.id) != found.map(\.id) { videos = found }
    }

    /// Without the ones already waiting to be resumed.
    func shown(without resuming: Set<String>) -> [LocalVideoAsset] {
        Array(videos.filter { !resuming.contains($0.title) }.prefix(Self.most))
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in self.refresh() }
    }
}

/// On This Phone: the newest videos here, or the offer to show them.
struct NewestOnPhone: View {
    /// The titles in Continue Watching, which is above this.
    let resuming: Set<String>
    let isActive: Bool
    let onFailed: (String) -> Void

    @StateObject private var model = NewestVideos()
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared
    @ObservedObject private var picker = CastPicker.shared
    @State private var opening: String?
    /// Waiting for a TV to be chosen.
    @State private var toCast: CastQueueItem?
    @State private var sharing: SharedFile?
    @Environment(\.scenePhase) private var phase

    private static let isPad = UIDevice.current.userInterfaceIdiom == .pad

    var body: some View {
        let videos = model.shown(without: resuming)
        VStack(spacing: 0) {
            if model.access == .unasked {
                StartRow(
                    icon: Self.isPad ? "ipad" : "iphone",
                    title: "Your newest videos, here",
                    note: "iOS will ask you first",
                    action: "Show"
                ) { Task { await model.ask() } }
                    .padding(.horizontal, 16)
                    .padding(.bottom, HomeView.sectionGap)
            } else if !videos.isEmpty {
                SectionTitle(title: Self.isPad ? "On This iPad" : "On This iPhone") {
                    Shell.shared.open(.videos)
                }
                HomeRow {
                    ForEach(videos) { video in
                        HomePosterCard(
                            key: video.id,
                            title: video.displayTitle(showExtension: false),
                            picture: .library(video.id),
                            fallback: "film",
                            chip: video.durationLabel,
                            busy: opening == video.id
                        )
                        .onTapGesture { open(video) }
                        .contextMenu {
                            Button { open(video) } label: { Label("Play", systemImage: "play") }
                            Button { cast(video) } label: { Label("Play on TV", systemImage: "tv") }
                            Button { share(video) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        }
                    }
                }
                .padding(.bottom, HomeView.sectionGap)
            }
        }
        .onAppear { model.refresh() }
        // Allowed in Settings, or in Internal Storage, while this was not looked at.
        .onChange(of: isActive) { if $0 { model.refresh() } }
        .onChange(of: phase) { if $0 == .active { model.refresh() } }
        .onChange(of: connected) { if $0 { send() } }
        // Closed without a TV: the next one connected is for something else.
        .onChange(of: picker.isShowing) { if !$0, !connected { toCast = nil } }
        .sheet(item: $sharing) { ShareSheet(items: [$0.url]) }
    }

    private func open(_ video: LocalVideoAsset) {
        fetch(video) { url in
            LocalVideosModel.lastPlayedID = video.id
            PlaybackSession.shared.play(.library(video.id, title: video.title, url: url))
        }
    }

    private func share(_ video: LocalVideoAsset) {
        fetch(video) { sharing = SharedFile(url: $0) }
    }

    private func fetch(_ video: LocalVideoAsset, then: @escaping (URL) -> Void) {
        guard opening == nil else { return }
        opening = video.id
        Task {
            defer { opening = nil }
            guard let url = await LocalVideosModel.resolveURL(localIdentifier: video.id) else {
                onFailed("Couldn't open that video. It may still be in iCloud.")
                return
            }
            then(url)
        }
    }

    private var connected: Bool { panura.isTVConnected || chromecast.isConnected }

    private func cast(_ video: LocalVideoAsset) {
        toCast = CastQueueItem(
            id: video.id, title: video.displayTitle(showExtension: false),
            payload: .photo(localIdentifier: video.id), posterImage: video.thumbnail
        )
        if connected { send() } else { picker.open() }
    }

    private func send() {
        guard let item = toCast else { return }
        toCast = nil
        picker.isShowing = false
        if panura.isCasting || chromecast.isCasting {
            // Asked, because there is something on the TV to lose.
            CastFlow.shared.pendingQueue = item
        } else {
            CastFlow.shared.replace(with: [item])
        }
    }
}

private struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// A row of cards that runs off the side.
struct HomeRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) { content }
                .padding(.leading, 16)
                .padding(.trailing, 48)
        }
        .frame(height: 126)
        .padding(.top, 10)
    }
}
