import SwiftUI
import UIKit

/// Where a page is in the app's pile, each over the ones before it.
enum PageLevel: Hashable {
    case section(AppDestination)
    case links, saved, library, settings, cast

    /// The one on top of all that are open.
    @MainActor
    static var front: PageLevel {
        if CastPicker.shared.controlsOpen { return .cast }
        let shell = Shell.shared
        if shell.settings != nil { return .settings }
        if shell.library != nil { return .library }
        if shell.saved { return .saved }
        return shell.links ? .links : .section(shell.section)
    }
}

private struct PageLevelKey: EnvironmentKey { static let defaultValue: PageLevel? = nil }

extension EnvironmentValues {
    /// Nil outside the pile: in something presented over the whole app.
    var pageLevel: PageLevel? {
        get { self[PageLevelKey.self] }
        set { self[PageLevelKey.self] = newValue }
    }
}

/// What Back does on each page of the pile.
///
/// Asked when a finger comes in from the edge, and not kept switched on and off
/// as pages come and go: a page that stays alive while it is closed was not told
/// it had been opened, and swiping back on Saved Videos did nothing.
@MainActor
enum BackSwipe {
    final class Page {
        var action: () -> Void = {}
    }

    private static var pages: [PageLevel: [Page]] = [:]

    fileprivate static func add(_ page: Page, at level: PageLevel) {
        remove(page, at: level)
        pages[level, default: []].append(page)
    }

    fileprivate static func remove(_ page: Page, at level: PageLevel) {
        pages[level]?.removeAll { $0 === page }
    }

    /// The front page's way back, if it has one. The newest where a page has two:
    /// what to do with a selection stands in for its bar.
    static var action: (() -> Void)? { pages[PageLevel.front]?.last?.action }
}

extension View {
    /// A swipe in from the left edge does what this page's Back button does.
    func swipesBack(_ action: @escaping () -> Void) -> some View {
        modifier(SwipesBack(action: action))
    }

    /// The one swipe of all the pages in the pile.
    func pilesSwipeBack() -> some View {
        background { EdgeSwipe(action: { BackSwipe.action }).accessibilityHidden(true) }
    }
}

private struct SwipesBack: ViewModifier {
    @Environment(\.pageLevel) private var level
    @State private var page = BackSwipe.Page()
    let action: () -> Void

    func body(content: Content) -> some View {
        // Always the newest: what Back does depends on what the page shows.
        page.action = action
        return content
            .background {
                if level == nil { EdgeSwipe(action: { action }).accessibilityHidden(true) }
            }
            .onAppear { if let level { BackSwipe.add(page, at: level) } }
            .onDisappear { if let level { BackSwipe.remove(page, at: level) } }
    }
}

/// Apple's edge swipe comes with a `NavigationStack`, and the app's pages are not
/// in one. This is its recogniser on the whole window's worth of the page.
///
/// The page stays where it is while an arrow follows the finger: these pages open
/// and close without moving, and the one step back is often inside the page, with
/// nothing under it to show.
private struct EdgeSwipe: UIViewRepresentable {
    /// What going back does now. Nil where there is nowhere to go, and the touch
    /// is left to whatever is under it.
    let action: () -> (() -> Void)?

    func makeUIView(context: Context) -> EdgeSwipeAnchor { EdgeSwipeAnchor() }

    func updateUIView(_ view: EdgeSwipeAnchor, context: Context) { view.action = action }

    static func dismantleUIView(_ view: EdgeSwipeAnchor, coordinator: ()) { view.detach() }
}

extension UIView {
    /// The view everything around this one is in, up to what was presented: where
    /// a gesture hears of touches on any of it.
    var pageRoot: UIView? {
        var next: UIResponder? = self
        while let responder = next, !(responder is UIViewController) { next = responder.next }
        var controller = next as? UIViewController
        while let parent = controller?.parent { controller = parent }
        return controller?.view
    }
}

private final class EdgeSwipeAnchor: UIView, UIGestureRecognizerDelegate {
    /// How far the finger has to come for letting go to mean Back.
    private static let enough: CGFloat = 60

    var action: () -> (() -> Void)? = { nil }
    private lazy var swipe: UIScreenEdgePanGestureRecognizer = {
        let swipe = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(moved))
        swipe.edges = .left
        swipe.delegate = self
        return swipe
    }()
    private let arrow = SwipeArrow()
    private let tick = UIImpactFeedbackGenerator(style: .light)
    private var ready = false

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return detach() }
        guard let host = pageRoot, swipe.view !== host else { return }
        detach()
        host.addGestureRecognizer(swipe)
    }

    func detach() {
        swipe.view?.removeGestureRecognizer(swipe)
        arrow.removeFromSuperview()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        action() != nil
    }

    /// A list under the finger waits to hear that this is not a swipe back, which
    /// it hears at once for a touch anywhere but the edge.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        other is UIPanGestureRecognizer
    }

    @objc private func moved() {
        guard let host = swipe.view else { return }
        let far = max(0, swipe.translation(in: host).x)
        switch swipe.state {
        case .began:
            ready = false
            tick.prepare()
            // Not into the page's own view, which SwiftUI keeps for itself.
            let window = host.window ?? host
            arrow.come(into: window, at: swipe.location(in: window).y)
        case .changed:
            let now = far >= Self.enough
            if now, !ready { tick.impactOccurred() }
            ready = now
            arrow.follow(min(far / Self.enough, 1), ready: ready)
        case .ended:
            let speed = swipe.velocity(in: host).x
            arrow.leave()
            // A flick counts before it is far; one turned back on does not at all.
            if (ready && speed > -200) || (far > 20 && speed > 600) { action()?() }
        default:
            arrow.leave()
        }
    }
}

/// The arrow that comes in with the finger, and lights up once it is far enough.
private final class SwipeArrow: UIView {
    private static let size: CGFloat = 44
    private let image = UIImageView(
        image: UIImage(systemName: "arrow.left", withConfiguration: UIImage.SymbolConfiguration(
            pointSize: 17, weight: .semibold
        ))
    )

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
        isUserInteractionEnabled = false
        layer.cornerRadius = Self.size / 2
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        image.contentMode = .center
        image.frame = bounds
        addSubview(image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func come(into host: UIView, at y: CGFloat) {
        layer.removeAllAnimations()
        host.addSubview(self)
        // Beside the thumb and not under it.
        let top = host.safeAreaInsets.top + Self.size
        center.y = min(max(y - 60, top), host.bounds.height - Self.size)
        follow(0, ready: false)
    }

    /// `part` of the way there, 0 to 1.
    func follow(_ part: CGFloat, ready: Bool) {
        center.x = -Self.size / 2 + part * (Self.size + 14)
        alpha = min(1, part * 1.6)
        backgroundColor = UIColor(ready ? PanuraTheme.accent : PanuraTheme.surfaceContainerHigh)
        image.tintColor = UIColor(ready ? PanuraTheme.onAccent : PanuraTheme.onSurface)
    }

    func leave() {
        UIView.animate(withDuration: 0.18, animations: {
            self.center.x = -Self.size
            self.alpha = 0
        }, completion: { done in
            // Not when the next swipe has already brought it back.
            if done { self.removeFromSuperview() }
        })
    }
}
