import Foundation
import UIKit
import AVFoundation
import AVKit
import CoreImage
import MediaPlayer

/// Holds the view the picture is in, whose backing layer IS the AVPlayerLayer,
/// so it follows the bounds through rotation and zoom.
final class PlayerLayerView: UIView {
    private final class Picture: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    private let picture = Picture()
    var playerLayer: AVPlayerLayer { picture.layer as! AVPlayerLayer }

    /// Crop: the video's own size, or nil in every other mode. The picture then
    /// reaches past this view's edges instead of being cut off at them, so that
    /// pinching out brings its sides back.
    var covering: CGSize? {
        didSet { if covering != oldValue { setNeedsLayout() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        picture.isUserInteractionEnabled = false
        addSubview(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a file") }

    /// How tall the picture itself is, in points — not the view, the video
    /// inside it. Reported on every layout, because subtitle size is a
    /// percentage of it. See `AVPlayerModel.videoHeightChanged`.
    var onVideoHeight: ((CGFloat) -> Void)?
    private var lastReported: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = covering.map { PlayerPictureSize.covering(bounds.size, video: $0) } ?? bounds.size
        picture.frame = CGRect(
            x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
            width: size.width, height: size.height
        )
        // `videoRect` is computed by the layer's own layout, which has not
        // necessarily run by the time this has. Reading it a turn later is the
        // difference between the real rect and the one from before rotation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let height = self.playerLayer.videoRect.height
            guard height > 1, abs(height - self.lastReported) > 1 else { return }
            self.lastReported = height
            self.onVideoHeight?(height)
        }
    }
}

/// AVPlayer behind the same control overlay VLC uses.
///
/// What it adds over VLC: the system's Picture in Picture, AirPlay, hardware
/// decoding with HDR, and a player Apple maintains. What it cannot do on its
/// own is the other half of the plan: containers and audio codecs AVPlayer does
/// not read (MKV, AVI, DTS…) arrive with the FFmpeg path, and so do audio delay
/// and boost, which AVPlayer offers no hook for on a stream. Until then those
/// controls are hidden rather than inert — see the `supports…` flags.
///
/// Subtitles arrive two ways. Those inside an HLS stream AVPlayer renders itself,
/// styled from Settings through text style rules. Files sniffed from the page —
/// SRT, WebVTT, ASS, TTML — are fetched and timed here and drawn by
/// `SubtitleOverlay`, where outline, font and the delay control all apply. The
/// stream's own go there too while the picture is zoomed or subtitles are moved:
/// AVPlayer draws them into the picture, where the file wants them.
@MainActor
final class AVPlayerModel: NSObject, ObservableObject, PlayerEngine {
    /// Through the session, so a player screen rebuilt after Picture in
    /// Picture adopts the engine already playing instead of starting a second
    /// one over the top of it.
    static func makeEngine() -> AVPlayerModel { PlaybackSession.shared.appleEngine() }

    @Published var isPlaying = false
    @Published private(set) var hasEnded = false
    @Published var position: Float = 0
    @Published var displayTitle = ""
    @Published var elapsed = "0:00"
    @Published var remaining = "-0:00"
    @Published var total = "0:00"
    @Published var buffering = true
    @Published var failure: String?
    @Published var failureDetail: String?
    @Published private(set) var resumeEntryRemoved = false
    @Published var rate: Float = 1.0

    @Published var audioTracks: [PlayerTrack] = []
    @Published var subtitleTracks: [PlayerTrack] = []
    @Published var currentAudioId: Int = -1
    @Published var currentSubtitleId: Int = -1

    @Published var aspect: PlayerAspectMode = .fit
    @Published var subtitleDelayMs: Int = 0
    @Published var audioDelayMs: Int = 0
    @Published var audioBoost: Int = 100
    @Published var sleepRemaining: Int?
    @Published var qualities: [PlayerQuality] = []
    @Published var currentQualityId: String = PlayerQuality.auto.id
    @Published var videoIsPortrait: Bool?
    @Published private(set) var isPictureInPictureActive = false {
        didSet { streamSubtitlesMayMove() }
    }
    /// See `pictureScale` in `updatePictureScale`.
    @Published private(set) var pictureScale: CGFloat = 1

    /// The subtitle to draw over the picture now, or nil.
    @Published private(set) var overlaySubtitle: String?

    // Audio delay and boost arrive with the FFmpeg path.
    let supportsAudioDelay = false
    let supportsAudioBoost = false
    let supportsAirPlay = true
    /// Only while a sidecar track is on, because only those are timed here.
    /// Subtitles inside the stream are timed by AVPlayer, which has no offset.
    var supportsSubtitleDelay: Bool { currentSubtitleId >= Self.sidecarBase }
    var supportsPictureInPicture: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    private let player = AVPlayer()
    private weak var videoView: PlayerLayerView?
    /// Height of the picture on screen, in points. Drives subtitle size.
    private var videoHeightPoints: CGFloat = 0
    private var pictureInPicture: AVPictureInPictureController?

    private var item: MediaItem?
    var currentItem: MediaItem? { item }
    /// Set for one rebuild, to send a stream through the relay that would
    /// otherwise have played directly.
    private var forceRelay = false
    /// How the current attempt was actually opened.
    private var playedThroughRelay = false
    /// One relay retry per item; a second would loop on a stream that is dead.
    private var relayRetryUsed = false

    private var pendingResumeSeconds: Double?
    private var resumeApplied = false
    private var lastResumeSave = Date.distantPast
    private var lastNowPlaying = Date.distantPast

    private var rateBeforeBoost: Float = 1.0
    private var sleepTask: Task<Void, Never>?
    private var thumbnailCaptured = false
    private var thumbnailAttempts = 0
    private var videoOutput: AVPlayerItemVideoOutput?
    private weak var videoOutputItem: AVPlayerItem?

    private var audibleGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?

    /// Sidecar track ids start here, clear of the stream's own subtitle
    /// options, which are numbered from 0.
    static let sidecarBase = 1000
    private var sidecarTimeline: SubtitleTimeline?
    private var sidecarTask: Task<Void, Never>?
    /// The text encoding the sidecar was read with; a new choice reads it again.
    private var sidecarEncoding = ""
    private var subtitleObserver: Any?
    /// The stream's own subtitle on screen now, as text.
    private var streamSubtitle: String?
    private var streamSubtitleOutput: AVPlayerItemLegibleOutput?
    private var pinchZoom: CGFloat = 1
    /// Paused on purpose — the button, a remote, the sleep timer. Anything else
    /// that stops playback (an audio interruption, a web page grabbing the
    /// session) is undone once it ends; a pause the user asked for never is.
    private var userPaused = false
    /// The HLS format check and the no-picture watch, per item.
    private var supportTask: Task<Void, Never>?
    private var pictureWatch: Task<Void, Never>?

    /// Raised when this player cannot play the video's format: HEVC in MPEG-TS
    /// found by `AppleHLSSupport`, or no picture ever appearing. Auto hands the
    /// video to VLC on it; with the Apple player forced, the user reads it.
    static let unsupportedMessage = "The Apple player can't play this video's format. Choose Auto or VLC in Settings → Playback."

    private var timeObserver: Any?
    private var playerObservations: [NSKeyValueObservation] = []
    private var itemObservations: [NSKeyValueObservation] = []
    private var itemNotifications: [NSObjectProtocol] = []
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var remoteTargets: [(command: MPRemoteCommand, token: Any)] = []

    private var backgroundPlayEnabled: Bool {
        UserDefaults.standard.bool(forKey: "background_play") || PlaybackSession.shared.inBackground
    }

    private var resumeEnabled: Bool {
        UserDefaults.standard.object(forKey: "resume_playback") as? Bool ?? true
    }

    // MARK: lifecycle

    func makeVideoView() -> UIView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.onVideoHeight = { [weak self] height in
            Task { @MainActor in self?.videoHeightChanged(height) }
        }
        return view
    }

    func start(item: MediaItem, into view: UIView) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        if let view = view as? PlayerLayerView {
            videoView = view
            view.playerLayer.player = player
            setUpPictureInPicture(view.playerLayer)
        }
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true

        observePlayer()
        setupRemoteCommands()
        observeLifecycle()
        load(item)
    }

    func play(item newItem: MediaItem) {
        saveResume()
        load(newItem)
    }

    func replay() {
        guard let item else { return }
        hasEnded = false
        userPaused = false
        BrowsingStore.shared.beginWatching(item)
        player.seek(to: .zero)
        player.play()
    }

    /// Everything that belongs to one item, reset and opened. Shared by the
    /// first item and every next/previous.
    private func load(_ newItem: MediaItem) {
        item = newItem
        hasEnded = false
        displayTitle = newItem.title
        videoIsPortrait = nil
        qualities = []; currentQualityId = PlayerQuality.auto.id
        audioTracks = []; subtitleTracks = []
        currentAudioId = -1; currentSubtitleId = -1
        subtitleDelayMs = 0; audioDelayMs = 0
        failure = nil; failureDetail = nil; buffering = true
        pendingResumeSeconds = nil; resumeApplied = false
        relayRetryUsed = false; forceRelay = false
        thumbnailCaptured = false
        thumbnailAttempts = 0
        detachVideoOutput()
        userPaused = false
        clearSidecar()
        // Offered at once: the page's subtitle files are known before the
        // stream's own options have loaded.
        subtitleTracks = Self.sidecarTracks(newItem)

        if resumeEnabled {
            let saved = UserDefaults.standard.double(forKey: Self.resumeKey(newItem.url))
            if saved > 15 { pendingResumeSeconds = saved }
        }
        // Surface it on Home right away — the user may leave before the first
        // position save, and an item that never appears can't be resumed from.
        BrowsingStore.shared.beginWatching(newItem)

        buildAndPlay()
        loadQualities()
        checkSupport(newItem)
        watchForPicture(newItem)
    }

    /// (Re)builds the player item for the current source and starts it.
    private func buildAndPlay() {
        guard let item else { return }

        // The relay has one job left here: content type. A CDN serving an
        // extensionless playlist as text/plain gives AVPlayer nothing to
        // recognise it by; the relay re-serves it as application/vnd.apple.mpegurl.
        // It is also the retry after a direct failure — see `retryThroughRelay`.
        // Headers do NOT need it: AVURLAsset sends them itself, below.
        let path = item.url.path.lowercased()
        let needsTypeRelay = !item.isLocal && item.contentType == "hls" && !path.hasSuffix(".m3u8")
        let relay = !item.isLocal && (needsTypeRelay || forceRelay)
        let playURL = relay
            ? StreamProxy.shared.proxied(url: item.url, headers: item.headers, playlistHint: needsTypeRelay)
            // A saved download is served over HTTP by the relay; see StreamProxy.
            : (item.isLocal ? StreamProxy.shared.localURL(for: item.url) : item.url)
        playedThroughRelay = relay

        var options: [String: Any] = [:]
        if !relay, !item.headers.isEmpty {
            // Every captured header — Referer, Origin, User-Agent, Cookie — on
            // every request the asset makes: playlist, segments, keys. The key
            // is not in Apple's public headers, but it is the only way to give
            // AVURLAsset request headers without routing the whole stream
            // through the local relay, and iOS has honoured it for a decade.
            // The relay streams, so it would serve a file too — but a local
            // socket in the path buys nothing when the asset can send the
            // headers itself.
            options["AVURLAssetHTTPHeaderFieldsKey"] = item.headers
        }
        let asset = AVURLAsset(url: playURL, options: options)
        let playerItem = AVPlayerItem(asset: asset)
        // Three minutes ahead (Android 8de8aca), so a skip lands in what is already here (Android
        // c00dc30). Zero, the default, lets AVFoundation keep only a little.
        playerItem.preferredForwardBufferDuration = 180

        applySubtitleStyle(to: playerItem)
        applyQualityCap(to: playerItem)
        observeItem(playerItem)
        readStreamSubtitles(of: playerItem)
        player.replaceCurrentItem(with: playerItem)

        let defaultSpeed = UserDefaults.standard.object(forKey: "default_playback_speed") as? Double ?? 1.0
        rate = Float(defaultSpeed)
        // defaultRate is what play() uses, so a speed survives pause and resume
        // instead of snapping back to 1× the way `rate` alone would.
        player.defaultRate = rate
        player.play()

        loadMediaSelections(asset: asset, playerItem: playerItem)
    }

    /// Re-opens through the relay after a direct attempt failed. False when
    /// there is nothing left to try, which is the caller's cue to report it.
    ///
    /// A whole file is fine here: the relay streams it and passes Range
    /// through, so playback starts at once and seeking still works.
    @discardableResult
    private func retryThroughRelay() -> Bool {
        guard let item, !item.isLocal, !relayRetryUsed, !playedThroughRelay else { return false }
        relayRetryUsed = true
        forceRelay = true
        buffering = true
        let at = elapsedSeconds
        if at > 2 { pendingResumeSeconds = at }
        resumeApplied = false
        buildAndPlay()
        return true
    }

    func stop() {
        sleepTask?.cancel()
        sleepTask = nil
        saveResume()
        pictureInPicture?.stopPictureInPicture()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let subtitleObserver { player.removeTimeObserver(subtitleObserver) }
        subtitleObserver = nil
        sidecarTask?.cancel()
        supportTask?.cancel()
        pictureWatch?.cancel()
        playerObservations.removeAll()
        itemObservations.removeAll()
        for token in itemNotifications { NotificationCenter.default.removeObserver(token) }
        itemNotifications.removeAll()
        for token in lifecycleObservers { NotificationCenter.default.removeObserver(token) }
        lifecycleObservers.removeAll()
        removeRemoteCommands()
        detachVideoOutput()
        player.replaceCurrentItem(with: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        ScreenBrightness.restore()
    }

    // MARK: observation

    private func observePlayer() {
        guard timeObserver == nil else { return }
        playerObservations = [
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
                let status = p.timeControlStatus
                Task { @MainActor in self?.timeControlChanged(status) }
            },
            player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.streamSubtitlesMayMove() }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // Finer than the clock: a subtitle a quarter-second late reads as out of
        // sync, and a lookup is a binary search.
        subtitleObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateOverlay() }
        }
    }

    private func observeItem(_ playerItem: AVPlayerItem) {
        itemObservations = [
            playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
                Task { @MainActor in self?.itemStatusChanged(observed) }
            },
            playerItem.observe(\.presentationSize, options: [.new]) { [weak self] observed, _ in
                let size = observed.presentationSize
                Task { @MainActor in self?.detectVideoOrientation(size) }
            },
        ]
        for token in itemNotifications { NotificationCenter.default.removeObserver(token) }
        itemNotifications = [
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.reachedEnd() }
            },
        ]
    }

    private func timeControlChanged(_ status: AVPlayer.TimeControlStatus) {
        switch status {
        case .playing:
            isPlaying = true
            hasEnded = false
            buffering = false
        case .waitingToPlayAtSpecifiedRate:
            // The user wants playback and is waiting on the network: the pause
            // glyph is right, and the loading ring replaces it meanwhile.
            isPlaying = true
            buffering = true
        case .paused:
            isPlaying = false
            buffering = false
        @unknown default:
            break
        }
        updateNowPlaying(force: true)
    }

    /// Domain and code of an item error, then its underlying error when present.
    private static func describe(_ error: Error?) -> String? {
        guard let error = error as NSError? else { return nil }
        var text = "\(error.domain) \(error.code)"
        if let under = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " · \(under.domain) \(under.code)"
        }
        return text
    }

    private func itemStatusChanged(_ observed: AVPlayerItem) {
        guard observed === player.currentItem else { return }
        switch observed.status {
        case .readyToPlay:
            failure = nil
            applyAspect()
            // play() went out before the item was ready, and something may have
            // stopped it in between — most often the page's own video under
            // the player. Ready is the moment to insist.
            if !userPaused, player.rate == 0 { player.play() }
            // Readiness is when AVPlayer applies its own selection criteria,
            // which can quietly replace the subtitle the sheet shows as on.
            syncSubtitleSelection()
            applyResumeIfPending()
            updateNowPlaying(force: true)
        case .failed:
            // One more attempt, through the relay — a genuinely different
            // request: the playlist re-served with a playlist MIME type, every
            // segment under an extensionless URL with its real Content-Type,
            // decoy image headers stripped on the way through.
            if retryThroughRelay() { return }
            buffering = false
            isPlaying = false
            failureDetail = Self.describe(observed.error)
            failure = "This stream could not be opened."
            dropResumeIfSourceIsGone()
        default:
            break
        }
    }

    private func tick() {
        guard player.currentItem != nil else { return }
        let elapsedS = elapsedSeconds
        let durationS = totalSeconds
        position = durationS > 0 ? Float(elapsedS / durationS) : 0
        elapsed = PlayerClock.format(elapsedS)
        remaining = "-" + PlayerClock.format(max(0, durationS - elapsedS))
        total = PlayerClock.format(durationS)
        applyResumeIfPending()
        updateNowPlaying()
        if Date().timeIntervalSince(lastResumeSave) > 5 {
            lastResumeSave = Date()
            saveResume()
        }
    }

    /// Beside the direct start, never before it: a supported stream pays nothing.
    private func checkSupport(_ checked: MediaItem) {
        supportTask?.cancel()
        supportTask = Task { [weak self] in
            guard await AppleHLSSupport.isUnsupported(checked) else { return }
            guard let self, !Task.isCancelled, self.item?.id == checked.id else { return }
            self.raiseUnsupported()
        }
    }

    /// The backstop for what the format check cannot see. AVPlayer given video
    /// it cannot decode rarely says so: it plays the audio over a black screen,
    /// or never gets past loading. Three seconds of playback without a picture,
    /// or twenty seconds of trying without one, count as unsupported. A pause
    /// before the first picture restarts the clock — nothing is being tried.
    /// Runs on its own clock because the time observer does not fire while
    /// nothing plays.
    private func watchForPicture(_ watched: MediaItem) {
        pictureWatch?.cancel()
        pictureWatch = Task { [weak self] in
            var started = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.item?.id == watched.id, self.failure == nil else { return }
                guard let current = self.player.currentItem else { continue }
                if current.presentationSize != .zero { return }
                if self.userPaused {
                    started = Date()
                    continue
                }
                let playedWithoutPicture = current.status == .readyToPlay && self.elapsedSeconds > 3
                if playedWithoutPicture || Date().timeIntervalSince(started) > 20 {
                    self.raiseUnsupported()
                    return
                }
            }
        }
    }

    private func raiseUnsupported() {
        guard failure == nil else { return }
        pictureWatch?.cancel()
        player.pause()
        buffering = false
        isPlaying = false
        failure = Self.unsupportedMessage
    }

    private func reachedEnd() {
        isPlaying = false
        saveResume()
        updateNowPlaying(force: true)
        hasEnded = true
        PlaybackSession.shared.videoEnded { [weak self] in self?.play(item: $0) }
    }

    // MARK: transport

    var totalSeconds: Double {
        let d = player.currentItem?.duration.seconds ?? 0
        return d.isFinite && d > 0 ? d : 0
    }

    var elapsedSeconds: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? max(0, t) : 0
    }

    var skipInterval: Int {
        let v = UserDefaults.standard.integer(forKey: "skip_interval")
        return v > 0 ? v : 10
    }

    func togglePlay() {
        if player.timeControlStatus == .paused { resume() } else { pause() }
    }

    private func resume() {
        // At the end, play means from the top; AVPlayer otherwise sits on the
        // last frame and does nothing.
        if totalSeconds > 0, elapsedSeconds >= totalSeconds - 0.5 {
            player.seek(to: .zero)
        }
        userPaused = false
        player.play()
    }

    private func pause() {
        userPaused = true
        player.pause()
    }

    /// iOS pauses AVPlayer for a call, Siri, or another player taking the audio
    /// session. When that ends with permission to resume, carry on — unless
    /// the user had paused anyway.
    private func audioInterruption(began: Bool, shouldResume: Bool) {
        guard !began, shouldResume, !userPaused, player.currentItem != nil else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    func skipForward() { skip(skipInterval) }
    func skipBackward() { skip(-skipInterval) }

    private func skip(_ seconds: Int) {
        var target = max(0, elapsedSeconds + Double(seconds))
        if totalSeconds > 0 { target = min(target, totalSeconds) }
        seek(seconds: target)
    }

    func seek(to fraction: Float) {
        guard totalSeconds > 0 else { return }
        seek(seconds: Double(max(0, min(1, fraction))) * totalSeconds)
    }

    private func seek(seconds: Double) {
        // Shown at once, so a scrub does not snap back to the old position for
        // the moment the seek takes.
        if totalSeconds > 0 { position = Float(seconds / totalSeconds) }
        elapsed = PlayerClock.format(seconds)
        // Frame-exact for a local file, where it is cheap. A stream lands on
        // the nearest keyframe, as ExoPlayer does: anything tighter means
        // fetching from the keyframe before the target and decoding forward
        // over the network, which on a remote file with sparse keyframes
        // turned every scrub into a wait of several seconds.
        let local = item?.isLocal == true
        let tolerance = local ? CMTime.zero : CMTime.positiveInfinity
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        )
    }

    /// Exact even in a stream, for the A-B loop and the screenshot card, where
    /// the frame is the whole point. The wait is the price.
    func seekExact(seconds: Double) {
        position = totalSeconds > 0 ? Float(seconds / totalSeconds) : position
        elapsed = PlayerClock.format(seconds)
        player.seek(
            to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    /// AVPlayer plays up to 2× always; beyond it only what the item allows.
    var maxRate: Float { player.currentItem?.canPlayFastForward == true ? 4 : 2 }

    /// The end of the stretch around the playhead, not of the last one: after a
    /// jump back, what was fetched further on is not what plays next.
    var bufferedFraction: Double {
        guard totalSeconds > 0, let ranges = player.currentItem?.loadedTimeRanges else { return 0 }
        let now = player.currentTime()
        for value in ranges {
            let range = value.timeRangeValue
            guard range.containsTime(now) else { continue }
            let end = range.end.seconds
            return end.isFinite ? min(1, max(0, end / totalSeconds)) : 0
        }
        return 0
    }

    // MARK: live

    var isLive: Bool {
        guard let current = player.currentItem, current.status == .readyToPlay else { return false }
        return current.duration.isIndefinite
    }

    /// Within Android's tolerance of the newest point there is to play. True
    /// when that is unknown, so a live stream never offers "Go Live" for nothing.
    var isAtLiveEdge: Bool {
        guard isLive, let end = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end.seconds,
              end.isFinite else { return true }
        return end - elapsedSeconds <= 23
    }

    func goLive() {
        userPaused = false
        player.seek(to: .positiveInfinity)
        player.play()
    }

    func setRate(_ r: Float) {
        rate = r
        player.defaultRate = r
        if player.timeControlStatus != .paused { player.rate = r }
    }

    func beginSpeedBoost() { rateBeforeBoost = rate; setRate(2.0) }
    func endSpeedBoost() { setRate(rateBeforeBoost) }

    // MARK: tracks

    private func loadMediaSelections(asset: AVURLAsset, playerItem: AVPlayerItem) {
        Task { [weak self] in
            let audible: AVMediaSelectionGroup? = (try? await asset.loadMediaSelectionGroup(for: .audible)) ?? nil
            let legible: AVMediaSelectionGroup? = (try? await asset.loadMediaSelectionGroup(for: .legible)) ?? nil
            guard let self, playerItem === self.player.currentItem else { return }
            self.audibleGroup = audible
            self.legibleGroup = legible
            self.audioTracks = audible.map(Self.tracks) ?? []
            self.subtitleTracks = (legible.map(Self.tracks) ?? []) + Self.sidecarTracks(self.item)
            self.currentAudioId = Self.selectedIndex(in: audible, of: playerItem)
            // A sidecar picked while the options loaded stays picked.
            if self.currentSubtitleId < Self.sidecarBase {
                self.currentSubtitleId = Self.selectedIndex(in: legible, of: playerItem)
            }
            self.syncSubtitleSelection()
            self.applyPreferredLanguages()
        }
    }

    private static func tracks(_ group: AVMediaSelectionGroup) -> [PlayerTrack] {
        group.options.enumerated().map { PlayerTrack(id: $0.offset, name: $0.element.displayName) }
    }

    private static func selectedIndex(in group: AVMediaSelectionGroup?, of playerItem: AVPlayerItem) -> Int {
        guard let group,
              let selected = playerItem.currentMediaSelection.selectedMediaOption(in: group),
              let index = group.options.firstIndex(of: selected)
        else { return -1 }
        return index
    }

    func selectAudio(_ id: Int) {
        guard let group = audibleGroup, group.options.indices.contains(id) else { return }
        player.currentItem?.select(group.options[id], in: group)
        currentAudioId = id
    }

    func selectSubtitle(_ id: Int) {
        if id >= Self.sidecarBase {
            let index = id - Self.sidecarBase
            guard let item, item.subtitles.indices.contains(index),
                  !item.subtitles[index].isImage else { return }
            // One subtitle at a time: the stream's own goes off.
            if let group = legibleGroup { player.currentItem?.select(nil, in: group) }
            currentSubtitleId = id
            loadSidecar(item.subtitles[index], headers: item.headers, id: id)
            return
        }
        clearSidecar()
        guard let group = legibleGroup else { currentSubtitleId = -1; return }
        if id < 0 {
            player.currentItem?.select(nil, in: group)
            currentSubtitleId = -1
            return
        }
        guard group.options.indices.contains(id) else { return }
        player.currentItem?.select(group.options[id], in: group)
        currentSubtitleId = id
    }

    /// Makes the selection the sheet shows the one AVPlayer actually renders.
    ///
    /// A stream's default subtitle is reported as selected from the start, but
    /// while it is only AVPlayer's automatic pick it is often not drawn — the
    /// sheet says on, the screen shows nothing, and turning it off and on (an
    /// explicit select) fixes it. So it is selected explicitly here, the same
    /// call that toggle makes. With a sidecar on, the stream's own stays off.
    private func syncSubtitleSelection() {
        guard let group = legibleGroup, let playerItem = player.currentItem else { return }
        if currentSubtitleId >= Self.sidecarBase {
            playerItem.select(nil, in: group)
        } else if group.options.indices.contains(currentSubtitleId) {
            playerItem.select(group.options[currentSubtitleId], in: group)
        }
    }

    /// Best-effort match on the track name, as VLC does.
    func applyPreferredLanguages() {
        let defaults = UserDefaults.standard
        if let pa = defaults.string(forKey: "preferred_audio_language"), !pa.isEmpty,
           let t = audioTracks.first(where: { $0.name.range(of: pa, options: .caseInsensitive) != nil }) {
            selectAudio(t.id)
        }
        if let ps = defaults.string(forKey: "preferred_subtitle_language"), !ps.isEmpty,
           let t = subtitleTracks.first(where: { $0.name.range(of: ps, options: .caseInsensitive) != nil }) {
            selectSubtitle(t.id)
        }
    }

    // MARK: subtitles

    func adjustSubtitleDelay(_ deltaMs: Int) {
        subtitleDelayMs += deltaMs
        updateOverlay()
    }

    private static func sidecarTracks(_ item: MediaItem?) -> [PlayerTrack] {
        // Image tracks keep their index (ids map back into `item.subtitles`)
        // but are not offered: this player can only draw text.
        (item?.subtitles ?? []).enumerated().filter { !$0.element.isImage }.map {
            PlayerTrack(id: sidecarBase + $0.offset, name: $0.element.displayName)
        }
    }

    /// Fetches a page's subtitle file with the page's own headers — the host
    /// that gates the stream usually gates its subtitles too — and parses it off
    /// the main actor. A later pick cancels an earlier one still downloading.
    private func loadSidecar(_ track: SubtitleTrack, headers: [String: String], id: Int) {
        sidecarTask?.cancel()
        sidecarTimeline = nil
        overlaySubtitle = nil
        let encoding = UserDefaults.standard.string(forKey: "subtitle_encoding") ?? ""
        sidecarEncoding = encoding
        sidecarTask = Task { [weak self] in
            var request = URLRequest(url: track.url)
            request.timeoutInterval = 15
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            // Three tries. The first fetch races the stream's own opening
            // requests and a gated host sometimes drops it; with no retry the
            // track stayed selected and silent until it was picked again.
            for attempt in 0..<3 {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                }
                guard !Task.isCancelled else { return }
                guard let (data, response) = try? await URLSession.shared.data(for: request) else { continue }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { continue }
                let cues = await Task.detached { SubtitleParser.cues(from: data, encoding: encoding) }.value
                if cues.isEmpty { continue }
                guard let self, !Task.isCancelled, self.currentSubtitleId == id else { return }
                self.sidecarTimeline = SubtitleTimeline(cues: cues)
                self.updateOverlay()
                return
            }
        }
    }

    private func clearSidecar() {
        sidecarTask?.cancel()
        sidecarTask = nil
        sidecarTimeline = nil
        overlaySubtitle = nil
    }

    /// Positive delay shows subtitles later, as VLC's does.
    private func updateOverlay() {
        let text: String?
        if let timeline = sidecarTimeline {
            text = timeline.text(at: elapsedSeconds - Double(subtitleDelayMs) / 1000)
        } else {
            text = drawsStreamSubtitles ? streamSubtitle : nil
        }
        if text != overlaySubtitle { overlaySubtitle = text }
    }

    // MARK: the stream's own subtitles, while zoomed or moved

    /// Only on this screen: Picture in Picture and AirPlay show AVPlayer's own
    /// picture, without anything drawn over it here.
    /// In Crop AVPlayer would put them at the edge of the whole picture, which
    /// is off the screen.
    private var drawsStreamSubtitles: Bool {
        (aspect == .fill || abs(pinchZoom * pictureScale - 1) > 0.001 || SubtitlePosition.current != SubtitlePosition.standard)
            && !isPictureInPictureActive && !player.isExternalPlaybackActive
    }

    func placePicture(zoom: CGFloat, pan: CGSize) {
        guard zoom != pinchZoom else { return }
        pinchZoom = zoom
        streamSubtitlesMayMove()
    }

    /// Hands the stream's subtitles over to the screen, or back to AVPlayer.
    private func streamSubtitlesMayMove() {
        guard let output = streamSubtitleOutput else { return }
        let draws = drawsStreamSubtitles
        if output.suppressesPlayerRendering != draws { output.suppressesPlayerRendering = draws }
        updateOverlay()
    }

    /// Reads along from the start, so the line on screen is already known when
    /// a pinch begins.
    private func readStreamSubtitles(of playerItem: AVPlayerItem) {
        let output = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
        output.setDelegate(self, queue: .main)
        output.suppressesPlayerRendering = drawsStreamSubtitles
        playerItem.add(output)
        streamSubtitle = nil
        streamSubtitleOutput = output
    }

    private func streamSubtitleChanged(_ text: String?, from output: ObjectIdentifier) {
        // One still arriving from the video before this one.
        guard let current = streamSubtitleOutput, ObjectIdentifier(current) == output else { return }
        streamSubtitle = text
        updateOverlay()
    }

    func subtitleStyleChanged() {
        if let current = player.currentItem { applySubtitleStyle(to: current) }
        streamSubtitlesMayMove()
        let encoding = UserDefaults.standard.string(forKey: "subtitle_encoding") ?? ""
        if currentSubtitleId >= Self.sidecarBase, encoding != sidecarEncoding {
            selectSubtitle(currentSubtitleId)
        }
    }

    func addSubtitle(file: URL) {
        guard item != nil else { return }
        let track = SubtitleTrack(url: file, label: file.lastPathComponent, language: "")
        item?.subtitles.append(track)
        let id = Self.sidecarBase + (item?.subtitles.count ?? 1) - 1
        subtitleTracks.append(PlayerTrack(id: id, name: track.displayName))
        selectSubtitle(id)
    }

    /// The Subtitles settings, as text style rules for subtitles the stream
    /// itself carries. Applied in place — no reopen, unlike VLC.
    ///
    /// Size maps onto the same three steps: Medium (24) is AVPlayer's default
    /// size, Small and Large scale from it. Outline, encoding and embedded
    /// styles have no equivalent for stream subtitles and wait for the overlay.
    /// The picture changed size — rotation, or an aspect mode. Subtitles have
    /// to be re-sized against it; `PlayerSubtitleScale` explains why.
    private func videoHeightChanged(_ height: CGFloat) {
        updatePictureScale()
        guard abs(height - videoHeightPoints) > 1 else { return }
        videoHeightPoints = height
        if let item = player.currentItem { applySubtitleStyle(to: item) }
    }

    private func applySubtitleStyle(to playerItem: AVPlayerItem) {
        let defaults = UserDefaults.standard
        let size = defaults.object(forKey: "subtitle_size") as? Int ?? 24
        let color = defaults.object(forKey: "subtitle_color") as? Int ?? 0xFFFFFF
        let background = defaults.bool(forKey: "subtitle_background")
        let bold = defaults.bool(forKey: "subtitle_bold")
        let font = defaults.string(forKey: "subtitle_font") ?? ""

        let red = Double((color >> 16) & 0xFF) / 255
        let green = Double((color >> 8) & 0xFF) / 255
        let blue = Double(color & 0xFF) / 255

        var attributes: [String: Any] = [
            // Divided by how tall the picture is: this attribute is a
            // percentage of the video's height, so left alone it shrinks the
            // text along with a letterboxed video. See PlayerSubtitleScale.
            kCMTextMarkupAttribute_RelativeFontSize as String:
                Double(size) / 24 * 100 * PlayerSubtitleScale.factor(videoHeight: videoHeightPoints),
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, red, green, blue],
        ]
        if bold { attributes[kCMTextMarkupAttribute_BoldStyle as String] = true }
        if !font.isEmpty { attributes[kCMTextMarkupAttribute_FontFamilyName as String] = font }
        let outline = defaults.object(forKey: "subtitle_outline") as? Int ?? 4
        attributes[kCMTextMarkupAttribute_CharacterEdgeStyle as String] = outline > 0
            ? kCMTextMarkupCharacterEdgeStyle_Uniform
            : kCMTextMarkupCharacterEdgeStyle_None
        if background {
            attributes[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [1.0, 0.0, 0.0, 0.0]
        }
        playerItem.textStyleRules = AVTextStyleRule(textMarkupAttributes: attributes).map { [$0] }
    }

    // MARK: audio (arrives with FFmpeg)

    func adjustAudioDelay(_ deltaMs: Int) { audioDelayMs += deltaMs }
    func setAudioBoost(_ percent: Int) { audioBoost = max(100, min(200, percent)) }

    // MARK: picture

    func setAspect(_ mode: PlayerAspectMode) {
        aspect = mode
        applyAspect()
        // Gravity changed without the view changing size, so no layout pass
        // will report it — but the picture inside just resized.
        if let height = videoView?.playerLayer.videoRect.height { videoHeightChanged(height) }
    }

    private func applyAspect() {
        guard let layer = videoView?.playerLayer else { return }
        switch aspect {
        case .fit, .original: layer.videoGravity = .resizeAspect
        case .fill: layer.videoGravity = .resizeAspectFill
        case .stretch: layer.videoGravity = .resize
        }
        updatePictureScale()
        streamSubtitlesMayMove()
    }

    var videoSize: CGSize { player.currentItem?.presentationSize ?? .zero }

    /// 100%: one video pixel to one screen pixel.
    ///
    /// AVPlayerLayer has no gravity for it, so the picture is fitted and the
    /// view scales it from there. The fitted size is worked out from the view
    /// rather than read from `videoRect`, which is still the previous mode's
    /// for a moment after the gravity changes.
    private func updatePictureScale() {
        let video = videoSize
        videoView?.covering = aspect == .fill && video.width > 0 && video.height > 0 ? video : nil
        var scale: CGFloat = 1
        if aspect == .original, let view = videoView, let size = player.currentItem?.presentationSize,
           size.width > 0, size.height > 0, view.bounds.width > 0, view.bounds.height > 0 {
            let fitted = min(view.bounds.width / size.width, view.bounds.height / size.height)
            scale = 1 / (fitted * UIScreen.main.scale)
        }
        guard abs(scale - pictureScale) > 0.001 else { return }
        pictureScale = scale
        streamSubtitlesMayMove()
    }

    /// presentationSize already has the track's rotation applied, so a phone
    /// clip recorded upright reads as portrait — the case VLC needed a metadata
    /// probe for.
    private func detectVideoOrientation(_ size: CGSize) {
        updatePictureScale()
        guard videoIsPortrait == nil, size.width > 0, size.height > 0 else { return }
        videoIsPortrait = size.height > size.width
    }

    // MARK: quality

    /// Stays on the master playlist and caps the bitrate at the chosen
    /// rendition, instead of reopening the variant URL as VLC must. No rebuffer,
    /// no lost audio renditions, and Auto is simply the cap removed.
    func selectQuality(_ q: PlayerQuality) {
        currentQualityId = q.id
        if let current = player.currentItem { applyQualityCap(to: current) }
    }

    private func applyQualityCap(to playerItem: AVPlayerItem) {
        guard let q = qualities.first(where: { $0.id == currentQualityId }), q.url != nil else {
            playerItem.preferredPeakBitRate = 0
            playerItem.preferredMaximumResolution = .zero
            return
        }
        // A little headroom: the cap is inclusive in practice, but an exact
        // match against an advertised average is not a thing to rely on.
        playerItem.preferredPeakBitRate = q.bandwidth > 0 ? Double(q.bandwidth) + 1_000 : 0
        playerItem.preferredMaximumResolution = q.height > 0
            ? CGSize(width: 10_000, height: q.height)
            : .zero
    }

    private func loadQualities() {
        guard let item, !item.isLocal else { return }
        let type = item.contentType?.lowercased()
        guard type != "mp4", type != "dash" else { return }
        let path = item.url.path.lowercased()
        guard !path.hasSuffix(".mp4"), !path.hasSuffix(".mkv"),
              !path.hasSuffix(".webm"), !path.hasSuffix(".mpd")
        else { return }

        let url = item.url, headers = item.headers
        Task { [weak self] in
            let variants = await HLSVariants.fetch(url: url, headers: headers)
            guard variants.count > 1, let self, self.item?.url == url else { return }
            self.qualities = [PlayerQuality.auto] + variants.map {
                PlayerQuality(
                    id: "\($0.height)_\($0.bandwidth)",
                    label: $0.height > 0 ? "\($0.height)p" : "\($0.bandwidth / 1000) kbps",
                    url: $0.url,
                    bandwidth: $0.bandwidth,
                    averageBandwidth: $0.average,
                    height: $0.height
                )
            }
        }
    }

    // MARK: Picture in Picture

    private func setUpPictureInPicture(_ layer: AVPlayerLayer) {
        guard pictureInPicture == nil, AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        // Swiping home mid-video floats it, as every video app on iOS does.
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pictureInPicture = controller
    }

    /// Off while the video plays on as audio: whoever chose Play in Background
    /// did not ask for a floating window the moment they go home.
    func setFloatsWhenLeavingApp(_ on: Bool) {
        pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = on
    }

    func togglePictureInPicture() {
        guard let pictureInPicture else { return }
        if pictureInPicture.isPictureInPictureActive {
            pictureInPicture.stopPictureInPicture()
        } else {
            pictureInPicture.startPictureInPicture()
        }
    }

    // MARK: sleep timer

    /// Counts down and pauses — pause, not stop, so waking to it keeps your place.
    func startSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        sleepRemaining = minutes * 60
        sleepTask = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                guard let self, let left = self.sleepRemaining else { return }
                if left <= 1 {
                    self.sleepRemaining = nil
                    if self.isPlaying { self.pause() }
                    return
                }
                self.sleepRemaining = left - 1
            }
        }
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepRemaining = nil
    }

    var sleepLabel: String? {
        guard let left = sleepRemaining else { return nil }
        return left >= 60 ? "\(left / 60)m" : "\(left)s"
    }

    // MARK: lock screen / Control Center

    private func updateNowPlaying(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastNowPlaying) > 1 else { return }
        lastNowPlaying = Date()
        let title = item?.title ?? ""
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title.isEmpty ? "Panura" : title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: player.timeControlStatus == .playing ? Double(player.rate) : 0,
        ]
        if totalSeconds > 0 { info[MPMediaItemPropertyPlaybackDuration] = totalSeconds }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Targets are kept and removed on stop. Added and never removed, every
    /// player opened would stack another handler on the shared command centre.
    private func setupRemoteCommands() {
        guard remoteTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.preferredIntervals = [10]

        remoteTargets.append((center.playCommand, center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }))
        remoteTargets.append((center.pauseCommand, center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }))
        remoteTargets.append((center.togglePlayPauseCommand, center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlay() }
            return .success
        }))
        remoteTargets.append((center.skipForwardCommand, center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(10) }
            return .success
        }))
        remoteTargets.append((center.skipBackwardCommand, center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(-10) }
            return .success
        }))
        remoteTargets.append((center.changePlaybackPositionCommand, center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = e.positionTime
            Task { @MainActor in self?.seek(seconds: target) }
            return .success
        }))
    }

    private func removeRemoteCommands() {
        for target in remoteTargets { target.command.removeTarget(target.token) }
        remoteTargets.removeAll()
    }

    // MARK: background behaviour

    private func observeLifecycle() {
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.enteredBackground() }
        })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.enteringForeground() }
        })
        lifecycleObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(
                rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            )
            guard let type else { return }
            let began = type == .began
            let shouldResume = options.contains(.shouldResume)
            Task { @MainActor in self?.audioInterruption(began: began, shouldResume: shouldResume) }
        })
    }

    private func enteredBackground() {
        // Picture in Picture owns the layer while it runs.
        if isPictureInPictureActive || pictureInPicture?.isPictureInPictureActive == true { return }
        guard backgroundPlayEnabled else { pause(); return }
        // iOS pauses a player that is still attached to a layer when the app
        // leaves the screen. Detaching the layer is what lets the audio go on.
        videoView?.playerLayer.player = nil
    }

    private func enteringForeground() {
        videoView?.playerLayer.player = player
    }

    // MARK: resume

    private static func resumeKey(_ url: URL) -> String {
        ResumePosition.key(url.absoluteString)
    }

    private func applyResumeIfPending() {
        let total = totalSeconds
        guard !resumeApplied, let target = pendingResumeSeconds, total > 0,
              player.currentItem?.status == .readyToPlay else { return }
        resumeApplied = true
        // Never resume into the last 15s.
        guard target < total - 15 else { return }
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    private func saveResume() {
        // A dead source has already had its row deleted; saving on the way out
        // would re-add exactly the entry that was just dropped.
        guard !resumeEntryRemoved, resumeEnabled, let item, !item.isPrivate else { return }
        let e = elapsedSeconds, total = totalSeconds
        if total > 0, e > 15, e < total - 15 {
            UserDefaults.standard.set(e, forKey: Self.resumeKey(item.url))
        } else if total > 0 {
            // Not one that never loaded: it still has the place it was to start from.
            UserDefaults.standard.removeObject(forKey: Self.resumeKey(item.url))
        }
        BrowsingStore.shared.updateWatching(url: item.url, position: e, duration: total)
        captureThumbnailIfNeeded()
    }

    /// Only when the source is PROVEN gone — see VLCPlayerModel's twin for why
    /// a timeout must never count.
    private func dropResumeIfSourceIsGone() {
        guard let item, !resumeEntryRemoved else { return }
        if item.isLocal {
            guard !FileManager.default.fileExists(atPath: item.url.path) else { return }
            forgetResume(item)
            return
        }
        Task { [weak self] in
            let outcome = await StreamProbe.probe(url: item.url, headers: item.headers, ruleMatched: false)
            guard !outcome.active else { return }
            self?.forgetResume(item)
        }
    }

    private func forgetResume(_ item: MediaItem) {
        UserDefaults.standard.removeObject(forKey: Self.resumeKey(item.url))
        BrowsingStore.shared.removeWatching(url: item.url.absoluteString)
        resumeEntryRemoved = true
    }

    // MARK: screenshot

    func stepFrame(forward: Bool) {
        guard let current = player.currentItem else { return }
        pause()
        if (forward ? current.canStepForward : current.canStepBackward) {
            current.step(byCount: forward ? 1 : -1)
        } else {
            seekExact(seconds: elapsedSeconds + (forward ? 1.0 / 30 : -1.0 / 30))
        }
    }

    /// A file is read again at this exact time, which gives the frame upright
    /// and full size. A playlist cannot be read that way, so its frame comes
    /// from the decoder: an output is attached, the player is nudged so it draws
    /// the frame into it, and the output is taken straight off again — see
    /// `captureThumbnailIfNeeded` for what a lingering one does to HDR.
    func captureFrame() async -> UIImage? {
        guard let playerItem = player.currentItem else { return nil }
        let time = player.currentTime()

        let tracks = (try? await playerItem.asset.loadTracks(withMediaType: .video)) ?? []
        if !tracks.isEmpty {
            let generator = AVAssetImageGenerator(asset: playerItem.asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let image = try? await generator.image(at: time).image { return UIImage(cgImage: image) }
        }

        let output = AVPlayerItemVideoOutput(outputSettings: nil)
        playerItem.add(output)
        defer { playerItem.remove(output) }
        if player.timeControlStatus == .paused {
            _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        for _ in 0..<30 {
            if let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) {
                let frame = CIImage(cvPixelBuffer: buffer)
                return CIContext().createCGImage(frame, from: frame.extent).map { UIImage(cgImage: $0) }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }

    // MARK: thumbnail

    /// Takes the output away again. Nothing else may hold it: see below for why
    /// an attached output is not free.
    private func detachVideoOutput() {
        // The item it was added to, not whatever is current: by teardown the
        // player may already hold a different one, and removing an output from
        // an item that never had it is not what this is for.
        if let videoOutput, let videoOutputItem { videoOutputItem.remove(videoOutput) }
        videoOutput = nil
        videoOutputItem = nil
    }

    /// One frame per played item for the Continue Watching card, taken from the
    /// decoder's own output — a snapshot of the layer comes back black.
    ///
    /// The output is attached when the frame is due and removed the moment it
    /// arrives. It used to be added to every item at creation and left there for
    /// the whole film, which washed HDR video out: an iPhone recording is Dolby
    /// Vision over HLG, and an output asking for `32BGRA` makes the item produce
    /// 8-bit SDR-range frames — highlights clip, and a sunlit floor plays back
    /// pure white. Thirty seconds of decoding in a second format, all to take
    /// one 280-point still.
    ///
    /// It asks for no format at all now, so frames arrive however the decoder
    /// already had them.
    private func captureThumbnailIfNeeded() {
        guard !thumbnailCaptured, let item, isPlaying, elapsedSeconds > 15,
              let playerItem = player.currentItem else { return }

        guard let output = videoOutput else {
            // Attached on this pass, read on the next: there is no frame in an
            // output the instant it is added.
            let output = AVPlayerItemVideoOutput(outputSettings: nil)
            playerItem.add(output)
            videoOutput = output
            videoOutputItem = playerItem
            return
        }

        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else {
            thumbnailAttempts += 1
            // A format the copy cannot serve, or a stream that never fills it.
            // Give up rather than leave an output on the item for the rest of
            // the film, which is the whole bug this is written around.
            if thumbnailAttempts > 4 {
                thumbnailCaptured = true
                detachVideoOutput()
            }
            return
        }
        thumbnailCaptured = true
        detachVideoOutput()

        let image = CIImage(cvPixelBuffer: buffer)
        let scale = 280 / max(1, image.extent.width)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent),
              let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.8)
        else { return }

        let path = ResumeThumbnails.path(for: item.url)
        guard (try? data.write(to: URL(fileURLWithPath: path))) != nil else { return }
        BrowsingStore.shared.setThumbnail(url: item.url, path: path)
    }
}

extension AVPlayerModel: AVPlayerItemLegibleOutputPushDelegate {
    nonisolated func legibleOutput(
        _ output: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers nativeSamples: [Any],
        forItemTime itemTime: CMTime
    ) {
        let text = strings.map(\.string)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = ObjectIdentifier(output)
        Task { @MainActor in self.streamSubtitleChanged(text.isEmpty ? nil : text, from: source) }
    }

    /// A seek: the line that was up belongs to the old place.
    nonisolated func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
        let source = ObjectIdentifier(output)
        Task { @MainActor in self.streamSubtitleChanged(nil, from: source) }
    }
}

extension AVPlayerModel: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor in self.isPictureInPictureActive = true }
    }

    /// Only now is it safe to take the player screen down.
    ///
    /// The hand-off used to run off `willStart`, and PiP closed the instant it
    /// opened: AVKit animates its window out of the source layer's frame, and
    /// dismissing the screen mid-animation takes that layer out of the window
    /// underneath it. By `didStart` the PiP window owns the picture and the
    /// source layer is free to go anywhere — which is the offscreen park in
    /// `PlaybackSession`.
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor in PlaybackSession.shared.beginPictureInPicture() }
    }

    /// A start that never happened. Without this the flag set in `willStart`
    /// stays true for good, and everything that asks "is PiP running?" — the
    /// button's icon, the background handler that leaves the layer attached —
    /// answers wrongly for the rest of the video.
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor in self.isPictureInPictureActive = false }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController
    ) {
        Task { @MainActor in self.isPictureInPictureActive = false }
    }

    /// The restore button on the PiP window. The player screen is no longer
    /// underneath — it came down when PiP started, which is the point — so the
    /// session puts it back before the handler reports success.
    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        Task { @MainActor in
            PlaybackSession.shared.restore()
            completionHandler(true)
        }
    }
}
