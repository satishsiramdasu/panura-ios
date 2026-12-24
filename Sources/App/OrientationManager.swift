import UIKit

/// App-wide interface-orientation gate.
///
/// The tab UI is happy in any orientation (Info.plist allows portrait +
/// landscape), but the player wants two extra powers Info.plist alone can't give:
///   1. bias to landscape when a video opens, and
///   2. *lock* to whatever orientation the user is currently holding.
///
/// iOS routes `application(_:supportedInterfaceOrientationsFor:)` through here,
/// and `apply()` nudges the active scene to re-evaluate immediately (iOS 16
/// `requestGeometryUpdate`) instead of waiting for the next physical rotation.
enum OrientationManager {
    /// The mask the AppDelegate hands back to UIKit. Narrower than Info.plist on
    /// a phone, which declares landscape for the player's sake - see `reset`.
    static var mask: UIInterfaceOrientationMask = defaultMask {
        didSet { guard oldValue != mask else { return }; apply(force: forceNextUpdate) }
    }

    /// Whether the next mask change should *turn* the window or merely permit
    /// it to turn. Reset after every change, so forcing is always deliberate.
    private static var forceNextUpdate = true

    /// What the app allows with no player open. Also the launch value: `reset`
    /// runs when a player closes, so setting it only there would leave the
    /// first run of the app free to rotate until something had been played.
    private static var defaultMask: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }

    /// Allow free rotation (player open, or a page's video gone fullscreen).
    ///
    /// Permits, never forces. `requestGeometryUpdate` actively rotates the
    /// scene, and firing it while WebKit is presenting its own fullscreen
    /// window resized the window out from under a transition that had already
    /// measured itself - the page's player kept the portrait size it entered
    /// with and sat in a strip down one side of a landscape screen. Worse if
    /// the phone was already turned: the window jumped, the content did not,
    /// and even the system's own close button went out of reach.
    ///
    /// Widening the set needs no force anyway. Telling the system the app now
    /// accepts landscape is enough for it to follow the device, which is what
    /// the user is holding and therefore what they meant.
    static func allowAll() {
        forceNextUpdate = false
        mask = .allButUpsideDown
        forceNextUpdate = true
    }

    /// Restore the app-wide default (player closed).
    ///
    /// **Portrait on a phone, any orientation on an iPad.** Nobody browses the
    /// web sideways on a phone, and every screen in the app pays for the
    /// possibility: the header, the pill, the drawer and the Explore grid are
    /// all laid out for a tall narrow window, and a landscape phone is a wide
    /// short one with the keyboard taking most of it.
    ///
    /// This is the app's chrome only. The player is untouched - it calls
    /// `allowAll`, `applyVideoOrientation`, `rotate` and `lockCurrent` for
    /// itself, and landscape stays in `UISupportedInterfaceOrientations`
    /// because the plist is the ceiling: take landscape out of it and the
    /// player cannot ask for it either.
    static func reset() { mask = defaultMask }

    /// `reset`, and wait until the window has finished turning. At once when it
    /// has nothing to turn.
    @MainActor
    static func turnBack() async {
        guard honoursMask, currentInterfaceOrientation.isLandscape else {
            reset()
            return
        }
        // Already the mask when the video was pinned upright and the phone was
        // not: `reset` would then see no change and ask for nothing.
        if mask == defaultMask { apply(force: true) } else { reset() }
        let step: UInt64 = 30_000_000
        for _ in 0..<25 where !isUpright { try? await Task.sleep(nanoseconds: step) }
        // The window says it is upright when its turn begins, not when it ends.
        if isUpright { try? await Task.sleep(nanoseconds: 320_000_000) }
    }

    /// Whatever has just closed, the window is not left in a shape the app does
    /// not allow.
    static func settle() {
        guard honoursMask, let scene = activeScene,
              !mask.contains(UIInterfaceOrientationMask(rawValue: 1 << scene.interfaceOrientation.rawValue))
        else { return }
        apply(force: true)
    }

    private static var isUpright: Bool {
        guard let bounds = activeScene?.keyWindow?.bounds else { return true }
        return !currentInterfaceOrientation.isLandscape && bounds.height >= bounds.width
    }

    /// Auto-orient to match a video's shape (portrait clip → portrait, wide clip
    /// → landscape). Pins the family, like the manual rotate.
    static func applyVideoOrientation(portrait: Bool) {
        // Nothing to apply where the mask is ignored. Turning the *content* to
        // match a video's shape unasked would spin the picture under someone
        // who only pressed play, so the iPad letterboxes and leaves the turn to
        // the button.
        guard honoursMask else { return }
        mask = portrait ? .portrait : .landscape
    }

    /// Whether the system will act on `mask` at all.
    ///
    /// **False on iPad.** iPadOS ignores `supportedInterfaceOrientations` and
    /// `requestGeometryUpdate` for any app that supports multitasking, which
    /// this one does: `UIRequiresFullScreen` is unset and all four orientations
    /// are declared, both deliberately. So on an iPad the player's rotate
    /// button did nothing whatever - it set a mask nothing was going to read.
    ///
    /// The sanctioned fix is `UIRequiresFullScreen = true`, which costs Split
    /// View and Stage Manager across the whole app and is deprecated in iPadOS
    /// 26. `PlayerView` turns its own picture instead: no system involvement,
    /// nothing outside the player affected, and it survives the deprecation.
    static var honoursMask: Bool {
        UIDevice.current.userInterfaceIdiom != .pad
    }

    /// Manual rotate button — flip the pinned orientation family (portrait ⇄
    /// landscape) and force it. Because the resulting mask is a single family the
    /// app stays pinned there, so this rotates the player even when the device's
    /// auto-rotate lock is on. Mirrors Android's `RotationState.rotate()`.
    static func rotate() {
        mask = currentInterfaceOrientation.isLandscape ? .portrait : .landscape
    }

    /// Pin to the orientation currently on screen — the player's lock button.
    static func lockCurrent() {
        let o = currentInterfaceOrientation
        switch o {
        case .landscapeLeft:  mask = .landscapeLeft
        case .landscapeRight: mask = .landscapeRight
        case .portraitUpsideDown: mask = .portraitUpsideDown
        default: mask = .portrait
        }
    }

    static var isLocked: Bool {
        // A single-orientation mask means the user locked it. Only meaningful
        // while the player is open: with the player closed a phone sits at
        // `.portrait`, which is the default rather than a lock.
        ![.all, .allButUpsideDown].contains(mask)
    }

    private static var currentInterfaceOrientation: UIInterfaceOrientation {
        activeScene?.interfaceOrientation ?? .portrait
    }

    private static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// - Parameter force: ask the scene to *become* one of `mask` now, rather
    ///   than only re-reading what the app allows. Needed when narrowing to a
    ///   single orientation - the player's rotate and lock - because there the
    ///   whole point is to turn the picture without the device turning. Wrong
    ///   when widening, where the device is already the answer.
    private static func apply(force: Bool) {
        guard let scene = activeScene else { return }
        if force {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
        // The player's own controller as well: the system asks whichever is on top.
        var controller = scene.keyWindow?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
    }
}
