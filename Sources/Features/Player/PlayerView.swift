import SwiftUI
import UIKit
import AVKit
import UniformTypeIdentifiers

/// Full-screen player with a Panura-branded control overlay, over either engine
/// — `AVPlayerModel` or `VLCPlayerModel`, chosen by `PlayerScreen`:
/// gesture seeking / brightness / volume, ±skip, aspect zoom, controls-lock,
/// orientation-lock, PiP, audio + subtitle tracks, and A-V sync — plus
/// resume-from-position handled by the model.
///
/// The controls are Android's mobile player's: the same buttons in the same
/// groups and order, with the same artwork and sizes. What only iOS has takes a
/// place in that grouping (AirPlay leads the top-right pill) and what iOS cannot
/// do is left out rather than shown dead.
struct PlayerView<Model: PlayerEngine>: View {
    let item: MediaItem
    var playlist: PlayerPlaylist? = nil
    /// Auto's hand-over to VLC: called once, with the playlist position and a
    /// reason, when this player cannot play the current video. While it is set
    /// the error screen never shows — VLC replaces this view instead.
    var onUnsupported: ((Int, String) -> Void)? = nil
    /// On the VLC screen that took over from the Apple player: why it did. Its
    /// outcome is reported once, for the decision on keeping VLC.
    var switchReason: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var fallbackOutcomeReported = false
    @State private var handedOver = false
    /// On its way out, and turning the phone back first.
    @State private var closing = false
    @StateObject private var model = Model.makeEngine()

    /// The playing item's place in the playlist, as a source index. Kept in the
    /// playlist's queue, not here, so it outlives this screen.
    private var index: Int { playlist?.queue.index ?? 0 }

    // Control visibility
    @State private var showControls = true
    @State private var locked = false
    @State private var lockRevealed = false
    /// When the controls are due to go away, and when the lock button is.
    ///
    /// A deadline rather than a pending hide task, because a task has to be
    /// cancelled by whoever interrupts it and then re-armed by whoever finishes
    /// — and a single path that cancels without re-arming leaves the controls up
    /// forever. Scrubbing was exactly that path: the slider cancels the hide
    /// when the drag begins and re-arms it when SwiftUI reports the drag ended,
    /// and that report does not always arrive, because the binding's value is
    /// also being rewritten several times a second by playback. Every
    /// interaction now just pushes the deadline out; one ticker enforces it, and
    /// nothing can switch it off.
    @State private var hideAt: Date?
    @State private var lockHideAt: Date?
    @State private var ticker: Task<Void, Never>?
    /// When the scrub position last moved, by slider or by swipe.
    ///
    /// The controls must not time out from under a finger that is dragging
    /// them, and "is dragging" is exactly the fact SwiftUI is unreliable about.
    /// Movement is not: a scrub that has not moved for a few seconds is over,
    /// however it ended.
    @State private var lastScrubMove: Date?


    // Gesture HUD state
    @State private var seekPreview: Float?          // fraction while horizontal-dragging
    /// Chapters and scrub thumbnails, when the stream carries them. Empty and
    /// silent when it does not.
    @StateObject private var extras = HLSExtras()
    @State private var seekBase: Float = 0
    @State private var isGestureSeeking = false     // true only for the swipe-seek (not the slider)
    @State private var verticalAxis: PlayerZone?    // active vertical gesture: .left=brightness, .right=volume
    @State private var brightnessHUD: CGFloat?
    @State private var brightnessBase: CGFloat = 0
    @State private var volumeHUD: CGFloat?
    @State private var volumeBase: Float = 0
    @State private var speedBoosting = false
    @State private var flashZone: PlayerZone?
    /// Seconds the double taps have added up to, signed. Android counts them
    /// up the same way — tap again inside the window and it reads 20, then 30
    /// — which is what makes a run of taps one gesture rather than a flicker.
    @State private var flashSeconds = 0
    @State private var flashReset: Task<Void, Never>?
    @State private var hudClear: Task<Void, Never>?

    @AppStorage("subtitle_size") private var subtitleSize = 24
    @AppStorage("subtitle_color") private var subtitleColor = 0xFFFFFF
    @AppStorage("subtitle_background") private var subtitleBackground = false
    @AppStorage("subtitle_bold") private var subtitleBold = false
    @AppStorage("subtitle_font") private var subtitleFont = ""
    @AppStorage("subtitle_encoding") private var subtitleEncoding = ""
    @AppStorage("subtitle_embedded_styles") private var subtitleEmbedded = true
    @AppStorage("subtitle_outline") private var subtitleOutline = 4
    @AppStorage(SubtitlePosition.key) private var subtitlePosition = SubtitlePosition.standard
    @AppStorage("preferred_audio_language") private var preferredAudioLang = ""
    @AppStorage("preferred_subtitle_language") private var preferredSubtitleLang = ""
    // Which gestures are live, and how far a drag has to travel. Off means the
    // player ignores that gesture entirely — see GesturePreferencesView.
    @AppStorage("gesture_seek") private var gestureSeek = true
    @AppStorage("gesture_brightness") private var gestureBrightness = true
    @AppStorage("gesture_volume") private var gestureVolume = true
    @AppStorage("gesture_zoom") private var gestureZoom = true
    @AppStorage("gesture_double_tap") private var gestureDoubleTap = true
    @AppStorage("gesture_long_press") private var gestureLongPress = true
    @AppStorage("gesture_sensitivity") private var gestureSensitivity = 1.0

    /// Pinch zoom. 1 = fit as the aspect mode says; above that the picture is
    /// scaled up, below it shrunk, and `videoPan` says where it sits.
    @State private var videoZoom: CGFloat = 1
    @State private var videoPan: CGSize = .zero
    /// Scale when the current pinch started, so the gesture is relative.
    @State private var zoomBase: CGFloat = 1
    /// Shown while pinching, then faded — the same HUD brightness and volume use.
    @State private var zoomHUD: CGFloat?
    /// True between the first change of a pinch and its end. The HUD cannot
    /// stand in for this: it lingers for a moment after the gesture, and a
    /// second pinch inside that moment would measure from a stale base.
    @State private var pinching = false
    /// Which panel is open over the video, if any.
    @State private var panel: PlayerPanelKind?
    /// The bottom bar's open menu. Everything but its button steps back for it.
    @State private var quickMenu: QuickMenuKind?
    /// The video was playing when the panel opened, so it carries on after.
    @State private var pausedByPanel = false
    /// It was live, at the newest point: it goes back there, not to where it stopped.
    @State private var pausedAtLiveEdge = false
    /// A subtitle setting changed under the open panel. Told to the engine once,
    /// when the panel closes: VLC opens the media again for most of them, and the
    /// sample line shows each change meanwhile.
    @State private var subtitleStylePending = false
    /// An episode has ended and this is the one after it.
    @State private var upNext: UpNext?
    /// The episode list was opened from there: back to it, without the countdown,
    /// when that closes with nothing picked.
    @State private var lookedAtEpisodes = false
    @State private var pickingSubtitle = false
    /// The screenshot card is up.
    @State private var capturing = false
    /// One line over the video, said once.
    @State private var toast: String?
    @State private var toastClear: Task<Void, Never>?
    /// The picture mode just chosen, shown large for a moment.
    @State private var modeHUD: String?
    @State private var modeClear: Task<Void, Never>?
    /// Left-hand time counts down instead of up. A tap on it swaps the two.
    @State private var showsRemaining = false
    /// How much of the stream is here already. Read by the ticker, because it
    /// goes on growing while the video is paused and nothing else is published.
    @State private var buffered: Double = 0
    @State private var abRepeat = ABRepeat.off
    /// When the loop last jumped back, until the jump has landed.
    @State private var abJump: Date?

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.screenEdges) private var edges

    /// The iPad's rotate, which turns the picture because the system will not
    /// turn the window. Always false on a phone - see `OrientationManager`.
    @State private var contentRotated = false

    var body: some View {
        // The phone gets `content` and nothing around it.
        //
        // It briefly got the iPad's measuring wrapper too, and that was a
        // mistake: a `GeometryReader` reports a stale size through a rotation,
        // so a video going fullscreen in landscape was laid out at the portrait
        // width and sat in a tall strip down one side of the screen. The phone
        // never needed the wrapper - the system turns its window, so the frame
        // arrives correct without anything measuring it.
        //
        // Branching on `honoursMask` rather than on `contentRotated` is what
        // keeps this safe. It is a device constant, so a phone always takes
        // this path and an iPad always takes the other; the branch is never
        // crossed at runtime, and `content` is never rebuilt - which it would
        // be if the shape of the tree changed under a playing video.
        if OrientationManager.honoursMask {
            content
        } else {
            rotatableContent
        }
    }

    /// The iPad, which has to turn its own picture - see `OrientationManager`.
    ///
    /// A quarter turn with the frame's dimensions swapped, so the rotated
    /// picture fills the window rather than being cropped to the unrotated one.
    /// SwiftUI transforms hit-testing along with the view, so every gesture
    /// inside keeps working in the turned frame with no adjustment.
    ///
    /// Deliberately not `.ignoresSafeArea()`: the black ground and the video
    /// surface already ignore it for themselves inside `content`, and ignoring
    /// it again out here expands the frame the controls are laid out in, which
    /// puts the top row under the notch.
    private var rotatableContent: some View {
        GeometryReader { geo in
            content
                .frame(
                    width: contentRotated ? geo.size.height : geo.size.width,
                    height: contentRotated ? geo.size.width : geo.size.height
                )
                .rotationEffect(.degrees(contentRotated ? 90 : 0))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private var content: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            EngineVideoView(model: model, item: item)
                // Zoom is applied to the surface rather than to libVLC: the
                // decoder keeps rendering the same frames at the same cost, and
                // a scale on the layer is free and instant. Clipped, so a
                // zoomed picture cannot paint over the controls. An engine that
                // draws subtitles on the same surface scales only its picture.
                .scaleEffect(model.scalesOwnPicture ? 1 : videoZoom * model.pictureScale)
                .offset(model.scalesOwnPicture ? .zero : videoPan)
                .clipped()
                .ignoresSafeArea()
                .onAppear { model.placePicture(zoom: videoZoom, pan: videoPan) }
                .onChange(of: videoZoom) { _ in model.placePicture(zoom: videoZoom, pan: videoPan) }
                .onChange(of: videoPan) { _ in model.placePicture(zoom: videoZoom, pan: videoPan) }
            // Subtitles the engine hands over as text rather than drawing into the
            // picture. Above the video, beneath every control, never in the way
            // of a touch; lifted clear of the bottom bar while it shows.
            SubtitleOverlay(text: panel == .subtitles ? nil : model.overlaySubtitle, clear: showControls && !locked ? 150 : 0)

            // Mounts the hidden MPVolumeView so SystemVolume can drive it. Needs a
            // non-zero footprint for its UISlider to materialise; kept invisible.
            VolumeHost().frame(width: 1, height: 1).opacity(0.001).allowsHitTesting(false)

            gestureSurface.ignoresSafeArea()

            if let failure = model.failure, onUnsupported == nil {
                failureView(failure)
            } else if isLoading || model.failure != nil {
                // A failure about to be handed to VLC reads as loading, not as
                // an error the user is then told to ignore.
                LoadingRing(size: largeTransport ? 72 : 64)
            }

            if locked {
                lockOverlay
            } else {
                // Faded, never removed.
                //
                // A menu is presented *by* this overlay, so taking the overlay
                // out of the hierarchy tears an open menu down with it — which
                // is how a menu opened a moment before the auto-hide vanished a
                // quarter-second later, looking for all the world like the tap
                // had been ignored. Opacity keeps the presenter alive, so the
                // controls can time out underneath an open menu without
                // disturbing it.
                controlsOverlay
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)
                    .accessibilityHidden(!showControls)
                    .animation(.easeInOut(duration: 0.2), value: showControls)
            }


            // Above the controls so gesture feedback overlaps the middle buttons.
            hudLayer.allowsHitTesting(false)

            if let upNext, panel == nil {
                EpisodeEndView(
                    upNext: upNext,
                    counting: !lookedAtEpisodes,
                    onPlayNext: { goToNext() },
                    onReplay: { model.replay() },
                    onAllEpisodes: {
                        lookedAtEpisodes = true
                        panel = .playlist
                    },
                    onClose: { close() }
                )
                .transition(.opacity)
            }

            panelLayer
        }
        .fileImporter(isPresented: $pickingSubtitle, allowedContentTypes: Self.subtitleTypes) {
            if case let .success(url) = $0 { addSubtitle(url) }
        }
        // Cancelled as well: nothing else says so before iOS 17.
        .onChange(of: pickingSubtitle) { picking in
            guard !picking else { return }
            if pausedByPanel { pausedByPanel = false; resumeAfterPanel() }
            scheduleHide()
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Chapters and sprite sheets, if the stream has them. Keyed on the URL
        // so a next-in-playlist reloads them and a redraw does not.
        .onReceive(extras.$chapters) { chapters in
            BrowsingStore.shared.setChapters(chapters, url: playing.url)
        }
        .task(id: playing.url) {
            await extras.load(playing)
            await extras.prefetchPreviews()
        }
        .onAppear {
            OrientationManager.allowAll()
            scheduleHide()
            startTicker()
            // Back from the background, where the episode ended meanwhile.
            if model.hasEnded { episodeEnded() }
            PlayerAnalytics.opened(engine: engineName, item: item, switchReason: switchReason)
            #if DEBUG
            if let shown = ScreenshotMode.playerPanel { panel = shown; showControls = false }
            if let shown = ScreenshotMode.playerMenu { quickMenu = shown; hideAt = nil }
            if ScreenshotMode.isListing {
                model.setEqualizer(ScreenshotMode.equalizer(from: model.equalizer))
                Task { @MainActor in
                    // Once the size of the video is known. An iPad is far from its shape.
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if UIDevice.current.userInterfaceIdiom == .pad { model.setAspect(.fill) }
                }
            }
            #endif
        }
        .onDisappear {
            ticker?.cancel()
            // The session decides whether this dismissal ends the video. It
            // does not when Picture in Picture has just taken the picture —
            // that hand-off already moved playback to the background, and the
            // bar above the app bar is the way back. `stop()` lives in there.
            if PlaybackSession.shared.screenDismissed(by: model) { OrientationManager.reset() }
        }
        // Getting out of the way when PiP starts is the engine's call, not a
        // view's: it has to happen on *did* start, and only the engine's
        // delegate knows when that is. Watching `isPictureInPictureActive` from
        // here fired on *will* start instead, and killed PiP on the way in.
        .onChange(of: subtitleSize) { _ in subtitleStyleEdited() }
        .onChange(of: subtitleColor) { _ in subtitleStyleEdited() }
        .onChange(of: subtitleBackground) { _ in subtitleStyleEdited() }
        .onChange(of: subtitleBold) { _ in subtitleStyleEdited() }
        .modifier(SubtitleFileStyle(
            font: subtitleFont, encoding: subtitleEncoding, embedded: subtitleEmbedded,
            outline: subtitleOutline, position: subtitlePosition,
            changed: { subtitleStyleEdited() }
        ))
        .onChange(of: preferredAudioLang) { _ in model.applyPreferredLanguages() }
        .onChange(of: preferredSubtitleLang) { _ in model.applyPreferredLanguages() }
        .onChange(of: model.videoIsPortrait) { p in
            #if DEBUG
            if ScreenshotMode.holdsPortrait { return }
            #endif
            if let p { OrientationManager.applyVideoOrientation(portrait: p) }
        }
        .onChange(of: model.failure) { failure in
            guard let failure else { return }
            if let onUnsupported {
                guard !handedOver else { return }
                handedOver = true
                onUnsupported(index, failure == AVPlayerModel.unsupportedMessage ? "unsupported" : "failed")
            } else {
                PlayerAnalytics.failed(engine: engineName, item: item)
                reportFallbackOutcome(played: false)
                // Nothing played, so there is nothing to continue. Only in
                // this branch: the other one is handing the item to the second
                // engine, which may well play it.
                BrowsingStore.shared.discardUnplayed(url: playing.url)
            }
        }
        .onChange(of: model.isPlaying) { playing in
            if playing { reportFallbackOutcome(played: true) }
        }
        .onChange(of: model.hasEnded) { ended in
            if ended { episodeEnded() } else { withAnimation { upNext = nil } }
        }
    }

    /// The video on screen. `item` is the one the player was opened with; a
    /// playlist has moved on from it.
    private var playing: MediaItem { model.currentItem ?? item }

    /// The end of an episode that has another after it: offer that one.
    private func episodeEnded() {
        guard abRepeat == .off, let playlist, let show = playlist.show,
              let next = playlist.queue.next, show.episodes.indices.contains(next)
        else { return }
        withAnimation { showControls = false }
        hideAt = nil
        quickMenu = nil
        panel = nil
        capturing = false
        if locked { unlock(); showControls = false }
        lookedAtEpisodes = false
        withAnimation {
            upNext = UpNext(show: show.name, episode: show.episodes[next], automatic: Autoplay.isOn)
        }
    }

    /// Whatever has been opened over the video: a panel, the screenshot card,
    /// a line saying how something went.
    @ViewBuilder
    private var panelLayer: some View {
        if capturing {
            PlayerFrameCard(
                model: model,
                onClose: { withAnimation { capturing = false } },
                onResult: { say($0) }
            )
            .transition(.opacity)
        }
        if let panel {
            PlayerPanelHost(kind: panel, onClose: { panelClosed() }) {
                PlayerPanelContent(
                    model: model,
                    kind: panel,
                    playlist: playlist,
                    onAspect: { setAspect($0) },
                    onPlay: { playFromPanel($0) }
                )
            }
            // A fresh one per subject, so each opens from its own corner.
            .id(panel)
        }
        if let toast {
            Text(toast)
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .popupSurface(Capsule())
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 60)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    // MARK: gesture surface

    private var gestureSurface: some View {
        PlayerGestureSurface(
            onSingleTap: { toggleControls() },
            onDoubleTap: { handleDoubleTap($0) },
            onSeekBegan: {
                guard !locked, gestureSeek else { return }
                seekBase = model.position; seekPreview = model.position
                // Deliberately does NOT reveal the controls — a seek gesture only
                // shows its own HUD; controls stay in whatever state they were.
                isGestureSeeking = true
            },
            onSeekChanged: { dx in
                guard !locked, seekPreview != nil else { return }
                let total = model.totalSeconds
                guard total > 0 else { return }
                // Time-based, not fraction-based: a full-width swipe moves ~90s
                // regardless of length (it used to jump the whole video).
                let target = Double(seekBase) * total + Double(dx) * 90 * gestureSensitivity
                seekPreview = clamp01f(Float(target / total))
                extras.requestPreview(at: target)
                lastScrubMove = Date()
            },
            onSeekEnded: {
                guard !locked, let f = seekPreview else { return }
                model.seek(to: f); seekPreview = nil; isGestureSeeking = false
                extras.clearPreview()
                lastScrubMove = nil; scheduleHide()
            },
            onVerticalBegan: { beginVertical($0) },
            onVerticalChanged: { changeVertical($0) },
            onVerticalEnded: { endVertical() },
            onLongPressBegan: { beginBoost() },
            onLongPressEnded: { endBoost() },
            onPinchChanged: { scale in changeZoom(scale) },
            onPinchEnded: { endZoom() },
            onTwoFingerPan: { movePicture(by: $0) },
            canMovePicture: videoZoom != 1
        )
    }

    // MARK: pinch zoom

    /// Scales the video surface between 25% and 4×, the same range as Android.
    ///
    /// A cap, because past about 4× a 1080p frame is showing its own pixels and
    /// the gesture stops being useful. Below fit the picture shrinks into the
    /// screen; a pinch back out, or the aspect button, restores it. Near 100%
    /// it snaps, since landing on exactly fit by hand is otherwise luck. Crop
    /// has a second such place, where the whole picture has come into view, and
    /// shrinks on from there.
    private func changeZoom(_ scale: CGFloat) {
        guard !locked, gestureZoom else { return }
        if !pinching {
            pinching = true
            zoomBase = videoZoom
            hudClear?.cancel()
            // Every pinch is about the middle of the picture. One that had been
            // moved aside comes back first, or zooming further runs off into a
            // corner; dragging with two fingers moves it again afterwards.
            withAnimation(.easeOut(duration: 0.2)) { videoPan = .zero }
        }
        let whole = wholePictureZoom
        var next = min(max(zoomBase * scale, 0.25 * whole), 4)
        if let stop = [1, whole].first(where: { abs(next / $0 - 1) < 0.04 }) { next = stop }
        videoZoom = next
        zoomHUD = next
    }

    private func setAspect(_ mode: PlayerAspectMode) {
        model.setAspect(mode)
        resetZoom()
        modeClear?.cancel()
        modeHUD = mode.label
        modeClear = Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { modeHUD = nil }
        }
        scheduleHide()
    }

    /// A new aspect mode starts from fit, as on Android.
    private func resetZoom() {
        videoZoom = 1
        videoPan = .zero
    }

    private func endZoom() {
        pinching = false
        hudClear?.cancel()
        hudClear = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            withAnimation { zoomHUD = nil }
        }
    }

    /// Two-finger drag moves a zoomed or shrunk picture. Ignored at fit, where
    /// there is nowhere for it to go.
    private func movePicture(by delta: CGSize) {
        guard !locked, gestureZoom, videoZoom != 1 else { return }
        videoPan = clampPan(
            CGSize(width: videoPan.width + delta.width, height: videoPan.height + delta.height),
            zoom: videoZoom
        )
    }

    /// Zoomed in, it can be dragged as far as its own edge and no further, and
    /// not at all along a side that still fits: measured on the picture, not the
    /// screen, or a letterboxed video slides off into its black bars. Shrunk, it
    /// stays wholly on screen. Either way the slack is half the size difference,
    /// per axis.
    private func clampPan(_ pan: CGSize, zoom: CGFloat) -> CGSize {
        let screen = screenSize
        let picture = pictureSize(on: screen)
        let extraX = (picture.width * zoom - screen.width) / 2
        let extraY = (picture.height * zoom - screen.height) / 2
        let slackX = zoom > 1 ? max(0, extraX) : abs(extraX)
        let slackY = zoom > 1 ? max(0, extraY) : abs(extraY)
        return CGSize(
            width: min(max(pan.width, -slackX), slackX),
            height: min(max(pan.height, -slackY), slackY)
        )
    }

    private var screenSize: CGSize {
        let bounds = UIScreen.main.bounds.size
        return contentRotated ? CGSize(width: bounds.height, height: bounds.width) : bounds
    }

    /// The zoom at which all of the picture is on screen: 1, but in Crop less.
    private var wholePictureZoom: CGFloat {
        let video = model.videoSize
        guard model.aspect == .fill, video.width > 0, video.height > 0 else { return 1 }
        let screen = screenSize
        return PlayerPictureSize.fitting(screen, video: video).width
            / PlayerPictureSize.covering(screen, video: video).width
    }

    /// How big the picture is drawn before any pinch. The whole screen until the
    /// video's own size is known.
    private func pictureSize(on screen: CGSize) -> CGSize {
        let video = model.videoSize
        guard video.width > 0, video.height > 0 else { return screen }
        switch model.aspect {
        case .stretch:
            return screen
        case .fill:
            return PlayerPictureSize.covering(screen, video: video)
        case .fit:
            return PlayerPictureSize.fitting(screen, video: video)
        case .original:
            let pixels = UIScreen.main.scale
            return CGSize(width: video.width / pixels, height: video.height / pixels)
        }
    }

    private func handleDoubleTap(_ zone: PlayerZone) {
        guard !locked else { toggleControls(); return }
        // Off, a double tap is two single taps: show the controls, hide them
        // again — which is what it would have done before this gesture existed.
        guard gestureDoubleTap else { toggleControls(); return }
        switch zone {
        case .left:  model.skipBackward(); flashSkip(.left)
        case .right: model.skipForward();  flashSkip(.right)
        case .center: model.togglePlay()
        }
        scheduleHide()
    }

    private func beginVertical(_ zone: PlayerZone) {
        guard !locked else { return }
        guard zone == .left ? gestureBrightness : gestureVolume else { return }
        // Cancel any pending hide from a previous swipe — otherwise it fires
        // mid-gesture and the HUD vanishes under the finger.
        hudClear?.cancel()
        verticalAxis = zone
        if zone == .left {
            brightnessBase = ScreenBrightness.level; brightnessHUD = brightnessBase; volumeHUD = nil
        } else {
            volumeBase = SystemVolume.shared.level; volumeHUD = CGFloat(volumeBase); brightnessHUD = nil
        }
    }
    private func changeVertical(_ d: CGFloat) {
        // Drive off the tracked axis, NOT the HUD's presence — a stale clear
        // could nil the HUD and freeze the gesture.
        guard !locked, let axis = verticalAxis else { return }
        let travel = d * CGFloat(gestureSensitivity)
        if axis == .left {
            let b = clamp01(brightnessBase + travel); ScreenBrightness.set(b); brightnessHUD = b
        } else {
            let v = Float(clamp01(CGFloat(volumeBase) + travel)); SystemVolume.shared.set(v); volumeHUD = CGFloat(v)
        }
    }
    private func endVertical() {
        verticalAxis = nil
        hudClear?.cancel()
        hudClear = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard verticalAxis == nil else { return }   // a new swipe started; keep it
            withAnimation { brightnessHUD = nil; volumeHUD = nil }
        }
    }

    private func beginBoost() {
        guard !locked, gestureLongPress, model.isPlaying else { return }
        withAnimation { speedBoosting = true }; model.beginSpeedBoost()
    }
    private func endBoost() {
        guard speedBoosting else { return }
        withAnimation { speedBoosting = false }; model.endSpeedBoost()
    }

    /// The double-tap seek indicator: show it, and add this tap to the total.
    ///
    /// It used to show `skipInterval` flat and fade after 480ms, so tapping
    /// four times in a row restarted the same "10 seconds" four times — four
    /// fades, no sense of having moved 40. It now accumulates and holds for
    /// 750ms past the *last* tap, as Android does, so a run of taps reads as
    /// one continuous gesture.
    private func flashSkip(_ zone: PlayerZone) {
        // Turning round starts the count again: +10 then -10 is not zero, it
        // is a skip back.
        if flashZone != zone { flashSeconds = 0 }
        flashSeconds += (zone == .right ? 1 : -1) * model.skipInterval
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { flashZone = zone }

        flashReset?.cancel()
        flashReset = Task {
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) { flashZone = nil }
            flashSeconds = 0
        }
    }

    // MARK: HUD layer

    private var hudLayer: some View {
        ZStack {
            if let zoom = zoomHUD {
                modeText(String(format: "%.0f%%", zoom * 100))
            } else if let modeHUD {
                modeText(modeHUD)
            }
            if speedBoosting {
                Label("2×", systemImage: "forward.fill")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.black.opacity(0.4), in: Capsule())
                    .foregroundStyle(.white)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 44)
            }
            // Only for the swipe-seek gesture — the slider shows its own position,
            // and this HUD reliably clears when the gesture ends.
            if isGestureSeeking, let f = seekPreview { seekHUD(f) }
            // The HUD shows on the OPPOSITE edge from the touch: brightness (left
            // touch) → right, volume (right touch) → left. Mirrors the Android player.
            if let b = brightnessHUD {
                verticalHUD(icon: "sun.max.fill", value: b)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .padding(.trailing, 28)
            }
            if let v = volumeHUD {
                verticalHUD(icon: v <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: v)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.leading, 28)
            }
            if let z = flashZone { skipFlash(z) }
        }
    }

    /// Large and bare in the middle of the picture, as Android names a mode.
    private func modeText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 34, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 6)
    }

    private func seekHUD(_ f: Float) -> some View {
        let total = model.totalSeconds
        let target = Double(f) * total
        let delta = target - model.elapsedSeconds
        return VStack(spacing: 4) {
            if let chapter = extras.chapter(at: target)?.title {
                Text(chapter)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            Text(PlayerClock.format(target)).font(.title2.monospacedDigit().bold())
            Text("\(delta >= 0 ? "+" : "-")\(PlayerClock.format(abs(delta)))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Vertical capsule bar (Android VerticalProgressView): fill from the bottom,
    /// percentage on top, icon at the bottom.
    private func verticalHUD(icon: String, value: CGFloat) -> some View {
        let v = max(0, min(1, value))
        let pct = Int((v * 100).rounded())
        let barHeight: CGFloat = 190
        return ZStack(alignment: .bottom) {
            Color.black.opacity(0.45)
            PanuraTheme.accent.opacity(0.75).frame(height: barHeight * v)
            VStack {
                Text("\(pct)").font(.callout.monospacedDigit().weight(.semibold))
                Spacer()
                Image(systemName: icon).font(.system(size: 20))
            }
            .foregroundStyle(.white)
            .padding(.vertical, 16)
        }
        .frame(width: 44, height: barHeight)
        .clipShape(Capsule())
    }

    /// The double-tap seek indicator: chevrons and the amount, on a pill.
    ///
    /// It used to be a D-shaped wash covering 42% of the screen, edge to edge
    /// vertically. That is Android's shape, but Android draws it as a ripple
    /// that is gone in a few hundred milliseconds; held still it is simply a
    /// grey slab over half the video, and what it is telling you occupies a
    /// hundredth of it. The badge says the same thing and leaves the picture
    /// visible, which is the point of seeking.
    private func skipFlash(_ zone: PlayerZone) -> some View {
        let forward = zone == .right
        return GeometryReader { geo in
            SkipFlashContent(forward: forward, seconds: abs(flashSeconds))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
                // Grows out of the side it belongs to and only fades on the way
                // out — a shape that shrinks away again draws the eye back to
                // something that is already over.
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.86).combined(with: .opacity),
                    removal: .opacity
                ))
                .position(
                    x: forward ? geo.size.width * 0.76 : geo.size.width * 0.24,
                    y: geo.size.height / 2
                )
        }
    }

    // MARK: controls overlay

    private var controlsOverlay: some View {
        ZStack {
            Color.black.opacity(0.3)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar.padding(.top, topGap).opacity(chrome)
                Spacer(minLength: 0)
                bottomBar
            }
            .padding(.horizontal, PlayerMetrics.edge)
            // Above the centre transport, which is drawn after it. The scrub
            // preview hangs off the bar and the play button sat on top of it —
            // the thumbnail appeared to go *under* the button. Nothing else
            // overlaps, so this changes only that.
            .zIndex(1)

            // Transport on the TRUE screen center, independent of bar heights.
            // Hidden only during a swipe-seek (not a slider drag) so the seek HUD
            // reads clearly and the buttons reliably return when the finger lifts.
            if model.failure == nil {
                centerTransport.opacity(quickMenu != nil || isGestureSeeking || modeHUD != nil || zoomHUD != nil ? 0 : 1)
            }

            if let playlist, playlist.count > 1 {
                PlayerButtonGroup { iconButton("playlist", "Playlist") { open(.playlist) } }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, PlayerMetrics.edge)
                    .opacity(chrome)
            }
        }
        .foregroundStyle(.white)
        .overlayPreferenceValue(QuickMenuAnchors.self) { quickMenuLayer($0) }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            PlayerButtonGroup { iconButton("arrow_left", "Back") { close() } }
            MarqueeTitle(text: model.displayTitle.isEmpty ? item.title : model.displayTitle)
                .font(.headline)
            PlayerButtonGroup(ground: chrome) {
                if model.supportsAirPlay {
                    AirPlayButton()
                        .frame(width: PlayerMetrics.button, height: PlayerMetrics.button)
                        .groupedGlass()
                }
                iconButton("lock_open", "Lock controls") { lock() }
                moreMenu
            }
        }
    }

    /// 0 while a menu of the bottom bar is open: only its button stays.
    private var chrome: Double { quickMenu == nil ? 1 : 0 }

    /// The ⋮ button: everything that is not wanted often enough for a button
    /// of its own. The badge says what is running in there.
    private var moreMenu: some View {
        Menu {
            Button { open(.settings) } label: { menuLabel("Player settings", "settings") }
            Button { open(.sleep) } label: { menuLabel(sleepTitle, "timer") }
            if model.supportsEqualizer {
                Button { open(.equalizer) } label: { menuLabel("Equalizer", "equalizer") }
            }
            Button { playInBackground() } label: { menuLabel("Play in background", "headset") }
                .disabled(model.failure != nil)
            Button { startCapture() } label: { menuLabel("Screenshot", "camera") }
                .disabled(model.failure != nil)
            Button { cycleABRepeat() } label: { menuLabel(abRepeat.title, "loop_all") }
                .disabled(model.totalSeconds <= 0)
        } label: {
            PlayerGlyph("more_vert")
                .groupedGlass()
                .overlay(alignment: .topTrailing) {
                    if let badge = model.sleepLabel ?? abRepeat.badge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(PanuraTheme.onAccent)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(PanuraTheme.accent, in: Capsule())
                            .fixedSize()
                    }
                }
        }
        .menuOrder(.fixed)
        .holdsControls(holdForMenu)
        .accessibilityLabel("More")
    }

    private var sleepTitle: String {
        guard let left = model.sleepLabel else { return "Sleep timer" }
        return "Sleep timer (" + left + ")"
    }

    private func menuLabel(_ title: String, _ icon: String) -> some View {
        Label { Text(title) } icon: { Image("player_" + icon).renderingMode(.template) }
    }

    /// Buffering, and not because a hold-to-speed gesture outran the buffer —
    /// that one is the user's own doing and shows its own badge.
    private var isLoading: Bool { model.buffering && !speedBoosting && model.failure == nil }

    /// Android has two sizes, for a phone held up and a phone held sideways. An
    /// iPad has room for the larger one either way.
    private var largeTransport: Bool {
        verticalSizeClass == .compact || UIDevice.current.userInterfaceIdiom == .pad
    }

    private var centerTransport: some View {
        let side: CGFloat = largeTransport ? 58 : 48
        let sideIcon: CGFloat = largeTransport ? 34 : 28
        let middle: CGFloat = largeTransport ? 77 : 64
        let middleIcon: CGFloat = largeTransport ? 58 : 48
        return HStack(spacing: 40) {
            circleTransport("skip_prev", "Previous", size: side, icon: sideIcon) { goToPrevious() }
            // The spinner occupies this spot while the video is opening, so the
            // play button gives it up rather than sitting on top of it. Its
            // width is held, or the skip buttons would jump inwards and back
            // every time the stream rebuffers.
            if isLoading {
                Color.clear.frame(width: middle, height: middle)
            } else {
                circleTransport(
                    model.isPlaying ? "pause" : "play",
                    model.isPlaying ? "Pause" : "Play",
                    size: middle, icon: middleIcon
                ) {
                    model.togglePlay(); scheduleHide()
                }
            }
            circleTransport("skip_next", "Next", size: side, icon: sideIcon, enabled: canNext) { goToNext() }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Text(displayElapsed)
                    .font(.caption.monospacedDigit())
                    .contentShape(Rectangle())
                    .onTapGesture { showsRemaining.toggle(); scheduleHide() }
                    .accessibilityHint("Switches between time played and time left")
                ChapterScrubber(
                    fraction: Double(seekPreview ?? model.position),
                    cuts: chapterCuts,
                    buffered: buffered,
                    active: seekPreview != nil,
                    onScrub: { scrub(to: $0) },
                    onCommit: { commitScrub(to: $0) }
                )
                // An overlay, so the preview hangs above the bar without
                // moving it. It used to be a row inside this stack, which
                // pushed the whole bottom bar up into the middle of the screen
                // the moment a finger touched the slider — the controls
                // shifting under the finger that is using them.
                .overlay(alignment: .topLeading) { scrubPreviewLayer }
                // Time left (dimmed) stacked over total duration — matches Android.
                VStack(alignment: .trailing, spacing: 0) {
                    Text(model.remaining)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.65))
                    Text(model.total).font(.caption.monospacedDigit())
                }
            }
            .padding(.horizontal, PlayerMetrics.edge)
            .opacity(chrome)

            // The widest buttons that fit, tried in order, so the row can never
            // be wider than the screen and drag the seek bar and top bar out
            // with it.
            ViewThatFits(in: .horizontal) {
                ForEach(PlayerMetrics.buttonWidths, id: \.self) { width in
                    buttonRow.environment(\.playerButtonWidth, width)
                }
            }
        }
        // Android's: the system's own inset where there is one, 16 where the
        // screen's edge is bare.
        .padding(.bottom, edges.bottom > 0 ? 0 : 16)
    }

    /// Held sideways, or on a phone without a notch, nothing keeps the top bar
    /// off the edge of the glass once the status bar is hidden.
    private var topGap: CGFloat { edges.top > 0 ? 0 : PlayerMetrics.edge }

    private var buttonRow: some View {
        HStack(spacing: 8) {
            if model.isLive { livePill.opacity(chrome) }
            PlayerButtonGroup(ground: chrome) {
                quickButton(.audio, "audio_track", "Audio")
                quickButton(.subtitles, "subtitle_track", "Subtitles")
                if !model.qualities.isEmpty { quickButton(.quality, "quality", "Quality") }
            }
            Spacer(minLength: 0)
            PlayerButtonGroup(ground: chrome) {
                glyphButton("screen_rotation", "Rotate") { rotate(); scheduleHide() }
                    .opacity(chrome)
                quickButton(.speed, "speed", "Playback speed")
                aspectButton.opacity(chrome)
                if model.supportsPictureInPicture {
                    glyphButton("pip", "Picture in Picture") {
                        model.togglePictureInPicture(); scheduleHide()
                    }
                    .opacity(chrome)
                }
            }
        }
    }

    /// Android puts this in place of the track buttons. Here it joins them:
    /// a live stream can carry audio and subtitle tracks too.
    private var livePill: some View {
        let atEdge = model.isAtLiveEdge
        return Button { model.goLive(); scheduleHide() } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(hex: atEdge ? 0xE53935 : 0x9E9E9E))
                    .frame(width: 8, height: 8)
                Text(atEdge ? "LIVE" : "Go Live").font(.caption.weight(.semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: PlayerMetrics.button)
            .videoGlass(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(atEdge)
    }

    private func circleTransport(
        _ icon: String, _ label: String, size: CGFloat, icon iconSize: CGFloat, enabled: Bool = true,
        _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            PlayerIcon(icon, size: iconSize)
                .frame(width: size, height: size)
                .videoGlass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    /// Chapter starts as fractions of the whole, for the bar's cuts.
    ///
    /// Empty until the duration is known: every cut would otherwise be at zero
    /// and the bar would draw a stack of hairlines at its left edge.
    private var chapterCuts: [Double] {
        let total = model.totalSeconds
        guard total > 0, extras.chapters.count > 1 else { return [] }
        return extras.chapters.map { $0.start / total }
    }

    /// A finger is moving along the bar.
    ///
    /// Each move stamps the clock rather than cancelling the hide. That, and
    /// not an editing-ended callback, is what guarantees the controls
    /// eventually go — see `lastScrubMove`.
    private func scrub(to fraction: Double) {
        if seekPreview == nil { showControlsNow() }
        seekPreview = Float(fraction)
        lastScrubMove = Date()
        extras.requestPreview(at: fraction * model.totalSeconds)
    }

    private func commitScrub(to fraction: Double) {
        model.seek(to: Float(fraction))
        seekPreview = nil
        lastScrubMove = nil
        scheduleHide()
        extras.clearPreview()
    }

    /// The still under the thumb, floating above the bar and tracking it.
    ///
    /// Positioned by hand inside the scrubber's own width: at either end it
    /// stops with its edge over the end of the bar, which is as far as it can
    /// go and still be on screen, since the bar is the widest thing in the row.
    @ViewBuilder
    private var scrubPreviewLayer: some View {
        if let f = seekPreview, extras.hasPreviews || !extras.chapters.isEmpty {
            let seconds = Double(f) * model.totalSeconds
            GeometryReader { geo in
                ScrubPreview(
                    image: extras.preview,
                    reservesImage: extras.hasPreviews,
                    chapter: extras.chapter(at: seconds)?.title,
                    time: PlayerClock.format(seconds)
                )
                .offset(
                    x: previewX(CGFloat(f), in: geo.size.width),
                    y: -(ScrubPreview.height(withImage: extras.hasPreviews) + 8)
                )
            }
            .allowsHitTesting(false)
        }
    }

    private func previewX(_ fraction: CGFloat, in width: CGFloat) -> CGFloat {
        let centre = fraction * width - ScrubPreview.width / 2
        return min(max(centre, 0), max(0, width - ScrubPreview.width))
    }

    private var displayElapsed: String {
        let total = model.totalSeconds
        if showsRemaining, total > 0 {
            let at = seekPreview.map { Double($0) * total } ?? model.elapsedSeconds
            return "-" + PlayerClock.format(max(0, total - at))
        }
        if let f = seekPreview { return PlayerClock.format(Double(f) * total) }
        return model.elapsed
    }

    /// Tap for the next mode, hold for the list of them. Gestures rather than a
    /// Button, whose action would also fire when the hold is let go.
    private var aspectButton: some View {
        PlayerGlyph(model.aspect.icon)
            .groupedGlass()
            .onTapGesture { setAspect(model.aspect.next) }
            .onLongPressGesture(minimumDuration: 0.4) { open(.aspect) }
            .accessibilityElement()
            .accessibilityLabel("Video zoom")
            .accessibilityValue(model.aspect.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { setAspect(model.aspect.next) }
            .accessibilityAction(named: "Choose video zoom") { open(.aspect) }
    }

    /// A button of the bar that opens a menu: lit while its own is open, out of
    /// sight while another's is. Kept in place, so it never moves.
    private func quickButton(_ kind: QuickMenuKind, _ icon: String, _ label: String) -> some View {
        let lit = quickMenu == kind
        return Button { withAnimation(.easeOut(duration: 0.15)) { quickMenu = kind } } label: {
            if lit {
                PlayerGlyph(icon)
                    .foregroundStyle(PanuraTheme.onAccent)
                    .background(PanuraTheme.accent, in: Circle())
            } else {
                PlayerGlyph(icon).groupedGlass()
            }
        }
        .buttonStyle(.plain)
        .opacity(quickMenu == nil || lit ? 1 : 0)
        .anchorPreference(key: QuickMenuAnchors.self, value: .bounds) { [kind: $0] }
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func quickMenuLayer(_ anchors: [QuickMenuKind: Anchor<CGRect>]) -> some View {
        if let kind = quickMenu, let anchor = anchors[kind] {
            GeometryReader { geo in
                PlayerQuickMenu(
                    title: kind.title,
                    options: quickOptions(kind),
                    foot: quickFoot(kind),
                    button: geo[anchor],
                    onClose: { closeQuickMenu() }
                )
            }
            .transition(.opacity)
        }
    }

    private func closeQuickMenu() {
        withAnimation(.easeOut(duration: 0.15)) { quickMenu = nil }
        scheduleHide()
    }

    private func quickFoot(_ kind: QuickMenuKind) -> [QuickFoot] {
        switch kind {
        case .audio:
            return [QuickFoot(label: "Audio settings", leadsOn: true) { open(.audio) }]
        case .subtitles:
            return [
                QuickFoot(label: "Open a file", leadsOn: false) { pickSubtitle() },
                QuickFoot(label: "Subtitle settings", leadsOn: true) { open(.subtitles) },
            ]
        case .quality, .speed: return []
        }
    }

    private func quickOptions(_ kind: QuickMenuKind) -> [QuickOption] {
        switch kind {
        case .audio:
            let tracks = model.audioTracks.map { track in
                QuickOption(id: track.id, label: track.name, selected: model.currentAudioId == track.id) {
                    model.selectAudio(track.id)
                }
            }
            guard model.supportsAudioOff else { return tracks }
            return tracks + [QuickOption(id: -1, label: "Off", selected: model.currentAudioId < 0) {
                model.selectAudio(-1)
            }]
        case .subtitles:
            // Off is a row here as well as in the panel: turning them off is
            // half of what this button is opened for.
            return [QuickOption(id: -1, label: "Off", selected: model.currentSubtitleId < 0) {
                model.selectSubtitle(-1)
            }] + model.subtitleTracks.map { track in
                QuickOption(id: track.id, label: track.name, selected: model.currentSubtitleId == track.id) {
                    model.selectSubtitle(track.id)
                }
            }
        case .quality:
            return model.qualities.enumerated().map { index, quality in
                QuickOption(
                    id: index,
                    label: quality.label,
                    detail: quality.detail(durationSeconds: model.totalSeconds),
                    selected: model.currentQualityId == quality.id
                ) { model.selectQuality(quality) }
            }
        case .speed:
            return speeds.enumerated().map { index, speed in
                QuickOption(
                    id: index,
                    label: String(format: "%g×", Double(speed)),
                    selected: model.rate == speed
                ) { model.setRate(speed) }
            }
        }
    }

    /// The same speeds as Android, as far as this video goes. One set elsewhere,
    /// such as the default in Settings, is listed too, so something is ticked.
    private var speeds: [Float] {
        let offered: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3, 4]
        return Set(offered.filter { $0 <= model.maxRate } + [model.rate]).sorted()
    }

    // MARK: lock overlay

    private var lockOverlay: some View {
        ZStack {
            if lockRevealed {
                VStack {
                    HStack {
                        Spacer()
                        PlayerButtonGroup { iconButton("lock", "Unlock controls") { unlock() } }
                            .foregroundStyle(.white)
                    }
                    Spacer()
                }
                .padding(.horizontal, PlayerMetrics.edge)
                .padding(.top, topGap)
                .transition(.opacity)
            }
        }
    }

    // MARK: reusable buttons

    /// A button at Android's one size, wherever it stands.
    private func iconButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        glyphButton(icon, label, action).environment(\.playerButtonWidth, PlayerMetrics.button)
    }

    /// The same, at the width the bottom row settled on.
    private func glyphButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { PlayerGlyph(icon).groupedGlass() }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func failureView(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
            Text(text).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center)
            if let detail = model.failureDetail {
                Text(detail)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            // Said out loud rather than deleted silently, and only when
            // something was actually removed.
            if model.resumeEntryRemoved {
                Text("This link is no longer available, so it has been removed from Continue Watching.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }

    // MARK: actions

    /// Opens a panel. The controls go: it stands where they were. The video
    /// waits, so nothing is missed while choosing; only the equalizer lets it
    /// play on, being set by ear.
    private func open(_ kind: PlayerPanelKind) {
        withAnimation { showControls = false }
        hideAt = nil
        quickMenu = nil
        panel = kind
        if kind != .equalizer, model.isPlaying {
            pausedAtLiveEdge = model.isLive && model.isAtLiveEdge
            pausedByPanel = true
            model.togglePlay()
        }
    }

    /// The video waits here too.
    private func pickSubtitle() {
        hideAt = nil
        if model.isPlaying {
            pausedAtLiveEdge = model.isLive && model.isAtLiveEdge
            pausedByPanel = true
            model.togglePlay()
        }
        pickingSubtitle = true
    }

    /// Copied first. The picked file is only readable while this holds it open,
    /// and the engine reads it later, and again on every reopen.
    private func addSubtitle(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("subtitles", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            say("Could not open that file")
            return
        }
        model.addSubtitle(file: copy)
    }

    private static var subtitleTypes: [UTType] {
        ["srt", "vtt", "ass", "ssa", "ttml", "sub"].compactMap { UTType(filenameExtension: $0) } + [.text, .data]
    }

    private func panelClosed() {
        panel = nil
        if subtitleStylePending {
            subtitleStylePending = false
            model.subtitleStyleChanged()
        }
        if pausedByPanel {
            pausedByPanel = false
            resumeAfterPanel()
        }
    }

    private func resumeAfterPanel() {
        guard !model.isPlaying else { return }
        if pausedAtLiveEdge { model.goLive() } else { model.togglePlay() }
    }

    /// A choice from the playlist starts by itself, so closing the panel must
    /// not also set the old video going while the new one is being found.
    private func playFromPanel(_ item: Int) {
        let wasPlaying = pausedByPanel
        pausedByPanel = false
        advance(to: item) { if wasPlaying { resumeAfterPanel() } }
    }

    private func subtitleStyleEdited() {
        if panel == .subtitles { subtitleStylePending = true } else { model.subtitleStyleChanged() }
    }

    private func startCapture() {
        hideAt = nil
        withAnimation { showControls = false; capturing = true }
    }

    /// The screen closes and the sound goes on. No advert on the way out: the
    /// video has not ended.
    private func playInBackground() {
        ScreenBrightness.restore()
        Task {
            await OrientationManager.turnBack()
            PlaybackSession.shared.playInBackground()
        }
    }

    private func say(_ text: String) {
        toastClear?.cancel()
        withAnimation { toast = text }
        toastClear = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }

    // MARK: A-B repeat

    private func cycleABRepeat() {
        abRepeat = abRepeat.next(at: model.elapsedSeconds)
        abJump = nil
        scheduleHide()
    }

    /// Back to A once playback reaches B. Checked on the ticker.
    ///
    /// A jump takes a moment, and until it lands the engine still reports the
    /// old time. Asking again meanwhile would restart the seek every quarter
    /// second and it would never finish.
    private func loopIfNeeded(_ now: Date) {
        guard case let .loop(a, b) = abRepeat else { return }
        if let jumped = abJump {
            guard model.elapsedSeconds < b || now.timeIntervalSince(jumped) > 3 else { return }
            abJump = nil
        }
        guard model.elapsedSeconds >= b else { return }
        abJump = now
        model.seekExact(seconds: a)
    }

    /// The back arrow. Through the session, so the engine, its surface and the parking
    /// view all go together — `model.stop()` alone left the session holding a
    /// dead engine.
    ///
    /// A phone held to landscape is turned back first, and the screen goes once
    /// that is done. Both at once left the app sideways behind it: UIKit measures
    /// what it uncovers for the shape the window had when the dismissal began.
    private func close() {
        guard !closing else { return }
        closing = true
        queueAdIfEarned()
        if model.isPlaying { model.togglePlay() }
        Task {
            await OrientationManager.turnBack()
            PlaybackSession.shared.stop()
            dismiss()
        }
    }

    /// Asks for an interstitial on the way out, if enough was actually
    /// watched.
    ///
    /// Queued rather than shown. The ad has to arrive *after* this screen has
    /// gone — it is a cover presented by the root view, and a second
    /// presentation from the same presenter while this one is still up is the
    /// thing that silently does nothing. `RootTabView` flushes it from the
    /// cover's `onDismiss`.
    ///
    /// The watched check is the important half. Without it a stream that dies
    /// after eight seconds counts as playback ending, and somebody who was
    /// waiting on a video gets an advert for the trouble.
    private func queueAdIfEarned() {
        guard AdPolicy.watchedEnough(
                  seconds: model.elapsedSeconds,
                  duration: model.totalSeconds > 0 ? model.totalSeconds : item.durationSeconds
              )
        else { return }
        AdManager.shared.queue(.player)
    }

    private var engineName: String { Model.self == VLCPlayerModel.self ? "vlc" : "av" }

    private func reportFallbackOutcome(played: Bool) {
        guard let switchReason, !fallbackOutcomeReported else { return }
        fallbackOutcomeReported = true
        PlayerAnalytics.switchResult(played: played, item: item, reason: switchReason)
    }

    // MARK: playlist next / previous

    private var canNext: Bool { playlist?.queue.next != nil }

    /// Back to the start of this one, unless it has only just begun — then the
    /// one before it. Android's rule, and every music player's.
    private func goToPrevious() {
        if model.elapsedSeconds <= 3, let previous = playlist?.queue.previous {
            advance(to: previous)
        } else {
            model.seek(to: 0)
            scheduleHide()
        }
    }

    private func goToNext() {
        if let next = playlist?.queue.next { advance(to: next) }
    }

    private func advance(to newIndex: Int, ifMissing: @escaping () -> Void = {}) {
        guard let pl = playlist, newIndex >= 0, newIndex < pl.count else { return }
        if showControls { scheduleHide() }
        Task {
            if let next = await pl.load(newIndex) {
                pl.queue.index = newIndex
                // A and B are places in the video that is going away.
                abRepeat = .off
                abJump = nil
                model.play(item: next)
            } else {
                ifMissing()
            }
        }
    }

    private func lock() {
        withAnimation { locked = true; showControls = false; lockRevealed = true }
        scheduleHideLock()
    }
    private func unlock() { withAnimation { locked = false; lockRevealed = false; showControls = true }; scheduleHide() }

    // MARK: controls visibility

    private func toggleControls() {
        if locked {
            withAnimation { lockRevealed.toggle() }
            if lockRevealed { scheduleHideLock() }
            return
        }
        withAnimation { showControls.toggle() }
        if showControls { scheduleHide() }
    }
    private func showControlsNow() {
        if !showControls { withAnimation { showControls = true } }
        scheduleHide()
    }

    /// Push the controls' disappearance out. Called by everything the user can
    /// touch, and by the ticker itself while a scrub holds them open.
    /// The phone asks the system to turn the window; the iPad turns its own
    /// picture, because the system ignores the request there.
    private func rotate() {
        if OrientationManager.honoursMask {
            OrientationManager.rotate()
        } else {
            withAnimation(.easeInOut(duration: 0.25)) { contentRotated.toggle() }
        }
    }

    private func scheduleHide() {
        #if DEBUG
        // The screenshot run photographs the player, and a player whose controls
        // have timed out is a screenshot of a video. nil means "no hide due".
        if ScreenshotMode.isActive { hideAt = nil; return }
        #endif
        hideAt = Date().addingTimeInterval(PlayerTiming.autoHide)
    }

    /// A menu is open, or a row inside one was tapped without closing it.
    /// Holds the controls for as long as reading a list takes.
    private func holdForMenu() {
        #if DEBUG
        if ScreenshotMode.isActive { hideAt = nil; return }
        #endif
        hideAt = Date().addingTimeInterval(PlayerTiming.autoHideMenu)
    }

    private func scheduleHideLock() { lockHideAt = Date().addingTimeInterval(PlayerTiming.autoHideLock) }

    /// One timer for the lifetime of the player, checking both deadlines.
    ///
    /// A quarter-second beat: fine enough that the controls go at the moment
    /// they are due, coarse enough to cost nothing next to decoding video.
    private func startTicker() {
        ticker?.cancel()
        ticker = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
                let now = Date()
                loopIfNeeded(now)
                if showControls {
                    let ahead = model.bufferedFraction
                    if abs(ahead - buffered) > 0.002 { buffered = ahead }
                }
                if let m = lastScrubMove, now.timeIntervalSince(m) < 3 { scheduleHide(); continue }
                if locked {
                    if lockRevealed, let d = lockHideAt, now >= d {
                        withAnimation { lockRevealed = false }
                        lockHideAt = nil
                    }
                    continue
                }
                // An open menu holds them for as long as it is read.
                if showControls, quickMenu == nil, let d = hideAt, now >= d {
                    withAnimation { showControls = false }
                    hideAt = nil
                }
            }
        }
    }

    // MARK: clamps

    private func clamp01(_ v: CGFloat) -> CGFloat { max(0, min(1, v)) }
    private func clamp01f(_ v: Float) -> Float { max(0, min(1, v)) }
}

/// Three chevrons lighting in sequence over the running total.
///
/// The old version gave each chevron its own `repeatForever` animation with a
/// stagger delay. Three independent loops drift out of phase, SwiftUI starts
/// them whenever the view happens to appear rather than when the tap happened,
/// and the indicator only lived 480ms against a 1s cycle — so it was killed
/// mid-stride, at a different point every time. That is the whole reason it
/// looked wrong.
///
/// This is one driven cycle instead, the same six steps Android uses: the three
/// light up in turn, then go dark in the same order, 150ms apart. Deterministic,
/// starts at the beginning, and every run looks like every other.
private struct SkipFlashContent: View {
    let forward: Bool
    let seconds: Int

    @State private var step = 0

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: forward ? "chevron.right" : "chevron.left")
                        .font(.system(size: 16, weight: .heavy))
                        .opacity(lit(i) ? 1 : 0.16)
                }
            }
            Text("\(seconds) seconds")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                // The number is counting, so roll it rather than swap it.
                .contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.15)) { step = (step + 1) % 6 }
            }
        }
    }

    /// Whether chevron `i` is lit at the current step. Counted from the middle
    /// of the screen outwards, so the wave always travels the way the video is
    /// about to.
    private func lit(_ i: Int) -> Bool {
        let index = forward ? i : 2 - i
        switch step {
        case 0: return index == 0
        case 1: return index <= 1
        case 2: return true
        case 3: return index >= 1
        case 4: return index == 2
        default: return false
        }
    }
}


/// Android's circular progress indicator, drawn.
///
/// `ProgressView()` is iOS's spinner — a ring of tapering spokes — and it reads
/// as a system alert rather than as this app. Material's is one accent arc
/// sweeping a track: a quarter-circle that rotates at a constant speed while its
/// length breathes, which is what makes it look like it is making progress
/// rather than merely spinning.
private struct LoadingRing: View {
    var size: CGFloat = 44
    var lineWidth: CGFloat = 3.5

    @State private var rotation: Double = 0
    @State private var trim: CGFloat = 0.08

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.16), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: trim)
                .stroke(
                    PanuraTheme.accent,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(rotation))
        }
        .frame(width: size, height: size)
        .onAppear {
            // Two animations rather than one: a constant spin, and a sweep that
            // grows and shrinks against it. Together they give the arc its
            // varying speed — one animation can only ever produce a metronome.
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                rotation = 360
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                trim = 0.72
            }
        }
    }
}

// MARK: - Constants
//
// File scope because PlayerView is generic, and Swift allows no static stored
// properties in a generic type or in anything nested inside one.

/// Menu-related view helpers.
private extension View {
    /// Pushes the controls' auto-hide out when this menu is opened.
    ///
    /// A simultaneous gesture rather than wrapping the label in a Button: the
    /// Menu still gets the tap and still opens, and this runs alongside it.
    func holdsControls(_ onOpen: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture().onEnded { onOpen() })
    }
}

private enum PlayerTiming {
    static let autoHide: TimeInterval = 4

    /// How long the controls are held open while a menu is up.
    ///
    /// Four seconds is right for "you tapped something and are looking at the
    /// result" and wrong for "you are reading a list". A menu that is open is
    /// presented *by* the controls, so hiding them closes it — which is how a
    /// tap made a quarter-second before the deadline used to open a menu and
    /// dismiss it in the same breath. There is no callback for a menu being
    /// dismissed by a tap outside it, so this is a ceiling rather than a
    /// suspension: choose something and it drops back to `autoHide`.
    static let autoHideMenu: TimeInterval = 20

    static let autoHideLock: TimeInterval = 3
}

/// Common languages offered for the preferred-audio/subtitle pickers. Matched
/// (case-insensitively) against the engine's track names, so it's best-effort.
enum PlayerLanguages {
    static let common = [
        "English", "Hindi", "Tamil", "Telugu", "Malayalam", "Kannada", "Marathi",
        "Bengali", "Spanish", "French", "German", "Italian", "Arabic", "Japanese",
        "Korean", "Chinese", "Russian", "Portuguese", "Turkish",
    ]
}

/// The A-B loop: a stretch of the video played over and over.
private enum ABRepeat: Equatable {
    case off
    case start(Double)
    case loop(Double, Double)

    /// One button walks through it: set A, set B, clear.
    func next(at seconds: Double) -> ABRepeat {
        switch self {
        case .off:
            return .start(max(0, seconds))
        case let .start(a):
            // B has to come after A; a tap before it moves A instead.
            return seconds > a ? .loop(a, seconds) : .start(max(0, seconds))
        case .loop:
            return .off
        }
    }

    var title: String {
        switch self {
        case .off: return "A-B repeat: set A"
        case .start: return "A-B repeat: set B"
        case .loop: return "A-B repeat: clear"
        }
    }

    var badge: String? {
        switch self {
        case .off: return nil
        case .start: return "A"
        case .loop: return "A-B"
        }
    }
}

/// The subtitle settings that used to be out of the player's reach. Apart from
/// the others because one more `onChange` on that chain is one the compiler
/// gives up on.
private struct SubtitleFileStyle: ViewModifier {
    let font: String
    let encoding: String
    let embedded: Bool
    let outline: Int
    let position: Int
    let changed: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: font) { _ in changed() }
            .onChange(of: encoding) { _ in changed() }
            .onChange(of: embedded) { _ in changed() }
            .onChange(of: outline) { _ in changed() }
            .onChange(of: position) { _ in changed() }
    }
}
