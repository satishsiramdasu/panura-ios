import SwiftUI

/// What was found on a page:
///
///     [picture] the page's name
///     ── 5 videos found ──
///     (•) Best match
///         master.m3u8
///     Other options
///     ( ) ...
///     [Play] [Cast] [Save]
///
/// One is always picked, the best until somebody picks another, and the buttons
/// act on that one. They stay at the bottom of what can be seen of the sheet.
struct FoundVideosSheet: View {
    @ObservedObject var model: BrowserModel
    let saving: VideoSaving
    let onPlay: (ExtractedVideo) -> Void
    let onCast: (ExtractedVideo) -> Void
    let onSave: (ExtractedVideo) -> Void

    /// Nil while nobody has picked: then the best one is, whichever that is as
    /// the answers come in.
    @State private var pickedID: ExtractedVideo.ID?
    /// The rows as they stood when one was picked. From then on they stay where
    /// they are, and what is new goes to the end.
    @State private var order: [ExtractedVideo.ID] = []

    private var videos: [ExtractedVideo] {
        let best = model.orderedVideos
        return pickedID == nil ? best : best.keeping(order)
    }

    var body: some View {
        let videos = videos
        let picked = videos.first { $0.id == pickedID } ?? videos.first
        VStack(spacing: 0) {
            pageCard
            countRule(videos.count)
            if !videos.isEmpty, videos.allSatisfy({ $0.probeState == .inactive }) { allGone }
            ScrollView {
                rows(videos, picked: picked)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let picked {
                    VideoActions(
                        onPlay: { onPlay(picked) }, onCast: { onCast(picked) }, onSave: { onSave(picked) }
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .background { fade }
                    .stopsTouches()
                }
            }
        }
        .padding(.top, 24)
        .presentationDetents([.medium, .large])
        .glassSheet()
        .saveOptionsPanel(saving)
        // Length and picture for a plain file, looked up when it is the picked one.
        .task(id: picked?.id) { if let picked { model.lookUp(picked) } }
    }

    /// The end of the list, gone by the time it is under the buttons.
    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [PanuraTheme.surfaceContainer.opacity(0), PanuraTheme.surfaceContainer],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 18)
            PanuraTheme.surfaceContainer
        }
        .padding(.top, -18)
        .ignoresSafeArea(edges: .bottom)
    }

    // MARK: the page

    private var pageCard: some View {
        HStack(spacing: 12) {
            // One size, so every page's header is one height whatever it published.
            PosterThumb(
                url: model.posterURL, alternate: model.posterFallbackURL,
                fallback: "film", width: 120, height: 68, corner: 10
            )
            VStack(alignment: .leading, spacing: 8) {
                Text(model.pageTitle.isEmpty ? "Detected videos" : model.pageTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                WatchLaterPill(model: model)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .glassCard()
        .padding(.horizontal, 16)
    }

    private func countRule(_ count: Int) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
            Text(count == 1 ? "1 video found" : "\(count) videos found")
                .font(.caption.weight(.semibold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .fixedSize()
            Rectangle().fill(Color.white.opacity(0.10)).frame(height: 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// Every link has expired: the page has to hand out new ones.
    private var allGone: some View {
        HStack(spacing: 10) {
            Text("All streams unavailable. Reload page for fresh links.")
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Reload") { model.reload() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PanuraTheme.accent)
        }
        .padding(14)
        .background(PanuraTheme.error.opacity(0.16), in: GlassShape.card)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    // MARK: the videos

    @ViewBuilder
    private func rows(_ videos: [ExtractedVideo], picked: ExtractedVideo?) -> some View {
        let extras = videos.extras()
        let others = videos.dropFirst()
        VStack(alignment: .leading, spacing: 0) {
            if let best = videos.first {
                row(best, in: videos, extras: extras, picked: picked?.id == best.id)
                    .glassCard(selected: picked?.id == best.id && !others.isEmpty)
            }
            if !others.isEmpty {
                Text("Other options")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .padding(.leading, 4)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                GlassGroup {
                    ForEach(others) { video in
                        if video.id != others.first?.id { GlassHairline(inset: 48) }
                        row(video, in: videos, extras: extras, picked: picked?.id == video.id)
                            .background(PanuraTheme.tertiary.opacity(picked?.id == video.id ? 0.14 : 0))
                    }
                }
            }
        }
    }

    private func row(
        _ video: ExtractedVideo, in videos: [ExtractedVideo], extras: Set<ExtractedVideo.ID>, picked: Bool
    ) -> some View {
        FoundRow(
            video: video,
            // Said only when there is something to choose between.
            note: note(for: video, in: videos, extras: extras),
            alone: videos.count == 1,
            picked: picked
        ) {
            if pickedID == nil { order = videos.map(\.id) }
            pickedID = video.id
        }
        .contextMenu {
            Button(role: .destructive) { model.remove(video) } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private func note(
        for video: ExtractedVideo, in videos: [ExtractedVideo], extras: Set<ExtractedVideo.ID>
    ) -> FoundRow.Note? {
        guard videos.count > 1, video.probeState == .active else { return nil }
        if extras.contains(video.id) { return .extra }
        return video.id == videos.first?.id ? .best : nil
    }
}

/// One video: its mark, what it is called, and what is known about it.
private struct FoundRow: View {
    enum Note: String {
        case best = "Best match"
        case extra = "Ad or preview"
    }

    let video: ExtractedVideo
    let note: Note?
    /// Nothing to choose between, so nothing to choose with.
    let alone: Bool
    let picked: Bool
    let onPick: () -> Void

    private var dead: Bool { video.probeState == .inactive }

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 14) {
                if alone {
                    Image(systemName: "film").font(.system(size: 18)).foregroundStyle(PanuraTheme.accent)
                } else {
                    RadioMark(on: picked)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let note {
                        Text(note.rawValue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(note == .best ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                    }
                    Text(video.fileLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    facts
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if video.probeState == .pending { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(minHeight: 60)
            .opacity(dead ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!alone)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// How it was found, quality, length, size, then adaptive or progressive.
    private var facts: some View {
        HStack(spacing: 8) {
            if video.source != .unknown {
                Image(systemName: video.source.icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 20, height: 16)
                    .background(Color.white.opacity(0.08), in: GlassShape.round(4))
                    .accessibilityLabel(video.source.label)
            }
            if dead { tag("Inactive", PanuraTheme.error) }
            if let quality = video.probeResult?.qualityTag { tag(quality, PanuraTheme.accent) }
            if let length = video.probeResult?.duration { fact("clock", length) }
            if let size = video.probeResult?.fileSize { fact("externaldrive", size) }
            if let delivery { Text(delivery) }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(PanuraTheme.onSurfaceVariant)
        .lineLimit(1)
    }

    private func tag(_ text: String, _ ink: Color) -> some View {
        Text(text)
            .fontWeight(.bold)
            .foregroundStyle(ink)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(ink.opacity(0.14), in: GlassShape.round(4))
    }

    private func fact(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(text)
        }
    }

    /// Whether a quality can be chosen at all.
    private var delivery: String? {
        if let kind = video.probeResult?.hlsType { return kind }
        switch (video.contentType ?? video.url.pathExtension).lowercased() {
        case "hls", "m3u8", "dash", "mpd": return "Adaptive"
        case "mp4", "m4v", "mov": return "Progressive"
        case "webm": return "WebM"
        default: return nil
        }
    }
}

/// The three things to do with a video; only Play carries colour.
struct VideoActions: View {
    let onPlay: () -> Void
    let onCast: () -> Void
    let onSave: () -> Void
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared

    var body: some View {
        HStack(spacing: 8) {
            button("Play", main: true, action: onPlay) {
                Image(systemName: "play.fill").font(.system(size: 16, weight: .semibold))
            }
            button("Cast", action: onCast) {
                CastMark(connected: cast.isConnected || panura.isTVConnected).frame(width: 20, height: 20)
            }
            button("Save", action: onSave) {
                Image(systemName: "arrow.down.to.line").font(.system(size: 16, weight: .semibold))
            }
        }
    }

    private func button<Glyph: View>(
        _ title: String, main: Bool = false, action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                glyph().foregroundStyle(main ? PanuraTheme.onAccent : PanuraTheme.accent)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(main ? PanuraTheme.onAccent : PanuraTheme.onSurface)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .modifier(ActionGround(main: main))
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
    }
}

private struct ActionGround: ViewModifier {
    let main: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if main { content.accentGlass(GlassShape.card) } else { content.buttonGlass(GlassShape.card) }
    }
}

/// Keeps the page for later. The page and not the video: that address dies
/// within hours.
private struct WatchLaterPill: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = BrowsingStore.shared

    var body: some View {
        let url = model.currentURL?.absoluteString ?? ""
        let saved = store.isWatchLater(url)
        Button {
            if saved {
                store.removeWatchLater(url: url)
            } else {
                // Both pictures: the first is sometimes the one that won't load.
                store.addWatchLater(
                    url: url,
                    title: model.pageTitle.isEmpty ? (model.currentURL?.host ?? url) : model.pageTitle,
                    poster: model.posterURL?.absoluteString,
                    posterAlt: model.posterFallbackURL?.absoluteString
                )
            }
        } label: {
            Label(saved ? "In Watch Later" : "Watch Later", systemImage: saved ? "checkmark" : "clock")
                .font(.caption.weight(.semibold))
                .foregroundStyle(saved ? PanuraTheme.accent : PanuraTheme.onSurface)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glass(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(url.isEmpty)
        .accessibilityLabel(saved ? "Remove from Watch Later" : "Watch later")
    }
}

/// Points at the gold button the first time a page has a video.
struct FoundTip: View {
    let onClose: () -> Void
    @State private var down = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Video found on this page").font(.headline)
                Text("Tap the gold button to play it here, watch it on your TV or save it for later.")
                    .font(.subheadline)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(PanuraTheme.onSurface)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .popupSurface(GlassShape.round(16))
            Image(systemName: "arrow.down")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(PanuraTheme.accent)
                // Its middle over the button's.
                .frame(width: BarMetrics.height)
                .offset(y: down ? 8 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .background(Color.black.opacity(0.72))
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { down = true }
        }
    }
}
