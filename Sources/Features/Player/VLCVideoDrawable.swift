import Foundation
import UIKit
import VLCKit

/// What libVLC draws into, and how VLCKit 4 offers Picture in Picture.
///
/// In 3.x the drawable was a plain UIView, and the system PiP could not take
/// it: AVKit only floats an `AVPlayerLayer` or an `AVSampleBufferDisplayLayer`,
/// and libVLC exposed neither. VLCKit 4 renders through a sample-buffer display
/// layer itself, and turns PiP on when the drawable is an object that answers
/// the two protocols below — the same shape VLC for iOS uses. So the picture
/// still lands in the player's own view, through `addSubview`, while PiP gets a
/// controller (`pictureInPictureReady`) and a way to drive playback
/// (`mediaController`).
///
/// Not main-actor isolated: libVLC calls these from outside Swift concurrency.
/// VLC for iOS touches the view directly from the same callbacks.
final class VLCVideoDrawable: NSObject {
    /// The player's video view; the vout view is added inside it.
    weak var container: UIView?
    weak var player: VLCMediaPlayer?
    /// The model's corrected length, in milliseconds; 0 when unknown. Kept here
    /// because PiP asks from outside the main actor, and libVLC's own length is
    /// the value that needed correcting.
    var lengthMs: Int64 = 0

    /// Handed the PiP controller once the video output can float, and told
    /// whenever PiP starts or stops.
    var onPictureInPictureReady: ((VLCPictureInPictureWindowControlling) -> Void)?
    var onPictureInPictureChanged: ((Bool) -> Void)?

    init(container: UIView, player: VLCMediaPlayer) {
        self.container = container
        self.player = player
    }
}

extension VLCVideoDrawable: VLCDrawable {
    func addSubview(_ view: UIView!) {
        guard let view, let container else { return }
        view.frame = container.bounds
        // Rotation resizes the container; the picture has to follow it.
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }

    func bounds() -> CGRect {
        container?.bounds ?? UIScreen.main.bounds
    }
}

extension VLCVideoDrawable: VLCPictureInPictureDrawable {
    func mediaController() -> VLCPictureInPictureMediaControlling! {
        self
    }

    func pictureInPictureReady() -> ((VLCPictureInPictureWindowControlling?) -> Void)! {
        { [weak self] controller in
            guard let self, let controller else { return }
            controller.stateChangeEventHandler = { [weak self] started in
                self?.onPictureInPictureChanged?(started)
            }
            self.onPictureInPictureReady?(controller)
        }
    }
}

/// The PiP window's own play/pause/skip buttons and its progress bar. Times
/// are milliseconds throughout, as libVLC counts them.
extension VLCVideoDrawable: VLCPictureInPictureMediaControlling {
    func play() { player?.play() }

    func pause() { player?.pause() }

    func seek(by offset: Int64, completion: (() -> Void)!) {
        guard let player else { completion?(); return }
        _ = player.jump(withOffset: Int32(clamping: offset), completion: completion)
    }

    func mediaLength() -> Int64 {
        lengthMs > 0 ? lengthMs : (player?.media?.length.value?.int64Value ?? 0)
    }

    func mediaTime() -> Int64 {
        player?.time.value?.int64Value ?? 0
    }

    func isMediaSeekable() -> Bool {
        player?.isSeekable ?? false
    }

    func isMediaPlaying() -> Bool {
        player?.isPlaying ?? false
    }
}

/// libVLC's drawable container, which reports its size when it changes.
///
/// The container is the whole player area; the picture inside it is letterboxed
/// by libVLC. Only the model knows the video's aspect, so the size goes there
/// and the picture's height is worked out at that end — see
/// `VLCPlayerModel.videoHeightChanged`, and `PlayerSubtitleScale` for why any
/// of this is needed.
///
/// It also does the pinch zoom. libVLC's output view holds two views, the
/// picture and, over the whole area, the subtitles. Scaling the output scales
/// both and pushes the subtitles off the screen, so the picture is moved into a
/// view of its own and only that is scaled. A view between them rather than a
/// transform on libVLC's: it sets that view's `frame` whenever the picture
/// changes size, which is undefined on a view with a transform.
///
/// That view has to go when the picture does, see `ZoomedPicture`.
///
/// And it raises the subtitles, by moving their view: libVLC's own margin can
/// only be set before a player is made. Text a file puts at the top moves too.
final class VLCVideoContainerView: UIView {
    var onLayout: ((CGSize) -> Void)?
    private var lastReported: CGSize = .zero

    private var picture = ZoomedPicture()
    /// How far the subtitles are raised, as a part of the height.
    var subtitleRaise: CGFloat = 0 {
        didSet { if subtitleRaise != oldValue { holdPicture() } }
    }
    private var zoom: CGFloat = 1
    private var pan: CGSize = .zero
    /// A picture on its way back to the middle glides there, also while the
    /// pinch that sent it back goes on.
    private var glidesUntil = Date.distantPast

    func placePicture(zoom: CGFloat, pan: CGSize) {
        if pan == .zero, self.pan != .zero { glidesUntil = Date().addingTimeInterval(0.2) }
        self.zoom = zoom
        self.pan = pan
        let left = glidesUntil.timeIntervalSinceNow
        guard left > 0 else { holdPicture(); return }
        UIView.animate(
            withDuration: left, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]
        ) { self.holdPicture() }
    }

    /// Takes the picture libVLC is drawing to now. Called again as the video
    /// plays: libVLC makes a new one for every video, and after the background.
    /// Left alone until the first zoom, so a video never zoomed is as libVLC
    /// set it up.
    func holdPicture() {
        guard let output = subviews.last else { return }
        raiseSubtitles()
        guard zoom != 1 || pan != .zero || picture.superview != nil else { return }
        let drawn = output.subviews.filter { $0 !== picture && !Self.isSubtitles($0) }
        if picture.superview !== output {
            guard !drawn.isEmpty else { return }
            // One still holding the last video's picture stays with that.
            if !picture.subviews.isEmpty { picture = ZoomedPicture() }
            output.insertSubview(picture, at: 0)
        }
        if !drawn.isEmpty {
            UIView.performWithoutAnimation { drawn.forEach(picture.addSubview) }
        }
        layoutPicture()
    }

    /// By name: libVLC's own class, which no header declares. Should it ever be
    /// renamed, the subtitles zoom with the picture again and nothing breaks.
    static func isSubtitles(_ view: UIView) -> Bool {
        NSStringFromClass(type(of: view)).contains("Subpicture")
    }

    private func raiseSubtitles() {
        let raised = CGAffineTransform(translationX: 0, y: -subtitleRaise * bounds.height)
        for view in subviews.last?.subviews ?? [] where Self.isSubtitles(view) && view.transform != raised {
            view.transform = raised
        }
    }

    private func layoutPicture() {
        guard let output = picture.superview else { return }
        picture.bounds = CGRect(origin: .zero, size: output.bounds.size)
        picture.center = CGPoint(x: output.bounds.midX, y: output.bounds.midY)
        picture.transform = CGAffineTransform(translationX: pan.width, y: pan.height).scaledBy(x: zoom, y: zoom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPicture()
        raiseSubtitles()
        let size = bounds.size
        guard size.height > 1,
              abs(size.height - lastReported.height) > 1 || abs(size.width - lastReported.width) > 1
        else { return }
        lastReported = size
        onLayout?(size)
    }
}

/// Holds the picture while it is zoomed, and leaves with it. libVLC takes its
/// own views out when a video closes and then insists that none is left: with
/// this one still there, closing a zoomed video ends the app.
private final class ZoomedPicture: UIView {
    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a file") }

    override func willRemoveSubview(_ subview: UIView) {
        super.willRemoveSubview(subview)
        if subviews.allSatisfy({ $0 === subview }) { removeFromSuperview() }
    }
}
