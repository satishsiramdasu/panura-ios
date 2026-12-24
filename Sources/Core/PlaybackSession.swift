import SwiftUI

/// The video that is playing, and whether its screen is on top of the app.
///
/// **Why playback moved out of the player screen.** `PlayerView` used to own its
/// engine (`@StateObject`) and stop it in `onDisappear`, so the screen *was* the
/// playback — dismissing it ended the video. That is why Picture in Picture kept
/// the player up: the moment the screen went away, so did the thing PiP was
/// showing. The result was a PiP window floating over a full-screen player that
/// said the video was in PiP, with nothing to do but close it.
///
/// So the session outlives the screen. Playback starts here, the engine and its
/// video surface belong here, and the player screen becomes one way of looking
/// at it — full screen, or as the bar above the app bar while PiP or a TV has
/// the picture.
///
/// One presenter, in `RootTabView`, for the same reason: the bar has to be able
/// to bring the player back, and a cover owned by whichever screen happened to
/// start the video cannot be reopened once the user has walked away from it.
@MainActor
final class PlaybackSession: ObservableObject {
    static let shared = PlaybackSession()

    /// What is playing, with the list it came from so next/previous still work
    /// after the screen has been dismissed and rebuilt.
    struct Playing: Identifiable {
        let item: MediaItem
        let playlist: PlayerPlaylist?
        /// New for every `play`, so re-presenting the same URL still rebuilds
        /// the screen rather than being treated as the one already showing.
        let id = UUID()
    }

    /// Set to present the player, nil to take it down. The full-screen cover in
    /// `RootTabView` is bound to this.
    @Published var presented: Playing?

    /// What is still playing while `presented` is nil — PiP, or audio in the
    /// background. Drives the bar, and is what tapping it brings back.
    @Published private(set) var minimized: Playing?

    /// Playing on as audio, with no picture anywhere: the player's "Play in
    /// Background". Picture in Picture sets `minimized` too, but floats its own
    /// controls; this has none, so it is what puts the bar up.
    @Published private(set) var inBackground = false

    /// The live engine, kept here so it survives the screen. Exactly one is
    /// non-nil while something is playing.
    ///
    /// Two properties rather than one `any PlayerEngine`: `PlayerView` is
    /// generic over its model and an existential cannot be handed to it without
    /// a type-eraser that would have to forward every published property.
    @Published private(set) var apple: AVPlayerModel?
    @Published private(set) var vlc: VLCPlayerModel?

    /// The engine's own view, retained across presentations.
    ///
    /// It has to outlive the screen for PiP to survive at all, and the two
    /// engines need it for different reasons. `AVPictureInPictureController`
    /// retains its `AVPlayerLayer`, but the layer belongs to this view and a new
    /// screen would build a second one, leaving the controller pointing at the
    /// old. VLCKit holds its PiP controller *weakly* from the drawable, so
    /// losing this view ends PiP outright.
    private(set) var videoView: UIView?

    /// Where the surface waits while PiP has the picture: a view in the app's
    /// own window, not in any SwiftUI hierarchy.
    ///
    /// It was a SwiftUI overlay, and that is what broke PiP. Re-parenting could
    /// then only happen inside `updateUIView`, which SwiftUI runs *after* the
    /// cover has finished animating away — so the surface spent the whole
    /// dismissal with no window, and a layer with no window is a layer AVKit
    /// can drop. Parking is now a plain `addSubview` we can do in the same
    /// turn of the run loop that takes the screen down.
    private var parking: UIView?

    private init() {}

    var isPlayingSomething: Bool { presented != nil || minimized != nil }

    /// The item behind the bar, whichever state it is in.
    var currentItem: MediaItem? { (presented ?? minimized)?.item }

    // MARK: starting and stopping

    /// Every screen plays through this rather than presenting its own cover.
    func play(_ item: MediaItem, playlist: PlayerPlaylist? = nil) {
        // A new video replaces whatever was in the background; two engines
        // running at once is two soundtracks.
        if minimized != nil { stop() }
        Newcomer.hasPlayed()
        // UIKit gives the keyboard back to the field that had it once a cover is
        // gone: a player opened out of a search closed into one coming up in the
        // middle of the turn back to portrait.
        Keyboard.dismiss()
        presented = Playing(item: item, playlist: playlist ?? episodes(around: item))
    }

    /// Anything played may be an episode. Whoever listed its show has left the
    /// order behind, and that is its next and previous.
    private func episodes(around item: MediaItem) -> PlayerPlaylist? {
        ShowQueues.shared.queue(for: item.url.absoluteString)
            .flatMap { PlayerPlaylist(show: $0, playing: item) }
    }

    /// A video has ended. With the player on screen, that offers the next
    /// episode; with nobody looking (Picture in Picture, audio behind another
    /// app or a locked phone) it goes straight on, as Android does.
    func videoEnded(play: @escaping (MediaItem) -> Void) {
        guard Autoplay.isOn,
              minimized != nil || UIApplication.shared.applicationState == .background,
              let playlist = (minimized ?? presented)?.playlist, playlist.show != nil,
              let next = playlist.queue.next
        else { return }
        let ended = playlist.queue.index
        Task {
            // Moved on by hand meanwhile, or closed.
            guard let item = await playlist.load(next), playlist.queue.index == ended, isPlayingSomething
            else { return }
            playlist.queue.index = next
            play(item)
        }
    }

    /// What a sheet asked for, waiting for that sheet to get out of the way.
    private var pending: Playing?

    /// Play this, but not yet — the caller is inside a sheet.
    ///
    /// The player is one `fullScreenCover`, on the root view. A sheet is
    /// presented *by* that same view, and UIKit will not present a second
    /// modal from a controller that is already presenting one: setting
    /// `presented` from inside a sheet either does nothing or lands whenever
    /// SwiftUI next feels like retrying, which is what made rows in the
    /// Library open a player only after the sheet was closed by hand, and then
    /// close again on their own.
    ///
    /// So the sheet does not present anything. It records what it wants, calls
    /// its own `dismiss()`, and the screen hosting it calls `flushPending()`
    /// from the sheet's `onDismiss` — which SwiftUI runs after the dismissal
    /// has actually finished. One presentation at a time, no guessing at an
    /// animation length, and the row feels like the row on Home.
    func playWhenDismissed(_ item: MediaItem, playlist: PlayerPlaylist? = nil) {
        pending = Playing(item: item, playlist: playlist ?? episodes(around: item))
    }

    /// Starts whatever `playWhenDismissed` was promised. Call from the
    /// `onDismiss` of any sheet that can play something.
    ///
    /// Harmless when nothing is waiting, which is every ordinary dismissal —
    /// so hosts can attach it without asking why the sheet closed.
    func flushPending() {
        guard let next = pending else { return }
        pending = nil
        if minimized != nil { stop() }
        Newcomer.hasPlayed()
        Keyboard.dismiss()
        presented = next
    }

    /// Forgets a queued item. For a sheet that decided against playing after
    /// it had already asked — nothing should start behind its back.
    func cancelPending() {
        pending = nil
    }

    /// The player screen is going away and the video is going with it.
    func stop() {
        apple?.stop()
        vlc?.stop()
        apple = nil
        vlc = nil
        videoView?.removeFromSuperview()
        videoView = nil
        parking?.removeFromSuperview()
        parking = nil
        minimized = nil
        inBackground = false
        presented = nil
    }

    /// Bring the full-screen player back — the bar tapped, or PiP asking to
    /// restore.
    func restore() {
        guard let playing = minimized else { return }
        inBackground = false
        apple?.setFloatsWhenLeavingApp(true)
        // Without animation, on purpose. Picture in Picture is already
        // animating its window back into the parked surface, which fills the
        // screen; a cover sliding up from the bottom on top of that is a
        // second, contrary movement, and the two together are what made
        // returning from PiP feel unlike every other iOS player.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            minimized = nil
            presented = playing
        }
    }

    // MARK: PiP hand-off

    /// Picture in Picture has the picture: get the screen out of the way.
    ///
    /// **Call this on *did* start, never on *will*.** AVKit animates the PiP
    /// window out of the source layer's on-screen frame, so pulling that layer
    /// out of the window while the animation is still running aborts the start
    /// — PiP closes the instant it opens, which is exactly what shipped.
    ///
    /// The order inside matters as much: park the surface first, *then* take
    /// the cover down. The surface never stops having a window, so there is no
    /// window for AVKit to find missing.
    func beginPictureInPicture() {
        guard let playing = presented else { return }
        park()
        minimized = playing
        presented = nil
    }

    /// Close the screen and keep the sound, as Android's button does. It goes on
    /// when the phone locks or the app is left, whatever the setting says: that
    /// is what was just asked for.
    func playInBackground() {
        guard let playing = presented else { return }
        park()
        minimized = playing
        inBackground = true
        apple?.setFloatsWhenLeavingApp(false)
        presented = nil
    }

    /// Moves the video surface into the window, out of the screen that is
    /// about to be destroyed.
    private func park() {
        guard let surface = videoView, let host = parkingView() else { return }
        surface.removeFromSuperview()
        surface.translatesAutoresizingMaskIntoConstraints = true
        surface.frame = host.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(surface)
    }

    /// A small view at the very back of the app's window. Behind every other
    /// view, so it is never seen, and in the window, so its layer is real.
    private func parkingView() -> UIView? {
        if let parking, parking.window != nil { return parking }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.filter { $0.activationState != .background }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return nil }
        // The size of the screen, not a thumbnail in the corner.
        //
        // AVKit animates the PiP window back to wherever its source layer is,
        // so a 160x90 box at the origin meant the picture flew to the top-left
        // corner and the player then slid up from the bottom. Full screen is
        // where the video is about to be, so the animation ends where the
        // player begins.
        let host = UIView(frame: window.bounds)
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.isUserInteractionEnabled = false
        window.addSubview(host)
        window.sendSubviewToBack(host)
        parking = host
        return host
    }

    /// Called by a player screen as it disappears, with the engine it had. False
    /// when that was only one engine's screen making way for the other's, and the
    /// player is still up.
    ///
    /// By the time this runs a PiP hand-off has already moved the video into
    /// the background — `minimized` is how it says so. Anything else is a real
    /// dismissal and ends playback.
    @discardableResult
    func screenDismissed(by engine: AnyObject) -> Bool {
        if !isCurrent(engine), apple != nil || vlc != nil { return false }
        if minimized == nil { stop() }
        return true
    }

    // MARK: engines

    /// Vends the engine for this playback, building it once. `makeEngine()` on
    /// each model routes here, so a player screen rebuilt after PiP adopts the
    /// engine that is already playing instead of starting a second one.
    func appleEngine() -> AVPlayerModel {
        if let apple { return apple }
        let model = AVPlayerModel()
        apple = model
        return model
    }

    func vlcEngine() -> VLCPlayerModel {
        if let vlc { return vlc }
        let model = VLCPlayerModel()
        vlc = model
        return model
    }

    /// The Apple player could not play it: VLC has the video from here. Call it in
    /// the same turn that puts VLC's screen up.
    ///
    /// The surface goes too. Kept, VLC's screen was given the Apple player's view
    /// and never started; and with the old engine still current, its screen
    /// disappearing closed the player that had just opened.
    func handOverToVLC() {
        let failed = apple
        apple = nil
        videoView?.removeFromSuperview()
        videoView = nil
        _ = vlcEngine()
        failed?.stop()
    }

    private func isCurrent(_ engine: AnyObject) -> Bool { engine === apple || engine === vlc }

    /// The engine's view, built on first use and kept afterwards. Nil for an
    /// engine that has been replaced: its screen may be drawn once more on its
    /// way out, and would start the video again. `started`
    /// says whether playback has already been handed this view — a screen
    /// rebuilt from PiP must adopt it rather than call `start` again, which
    /// would seek the video back to nothing.
    func surface(for engine: AnyObject, _ make: () -> UIView, start: (UIView) -> Void) -> UIView? {
        guard isCurrent(engine) else { return nil }
        if let videoView { return videoView }
        let view = make()
        videoView = view
        start(view)
        return view
    }
}
