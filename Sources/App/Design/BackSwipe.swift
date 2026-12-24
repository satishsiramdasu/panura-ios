import SwiftUI
import UIKit

private struct PageInFrontKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False for a page that stays alive under another one. Only the one in front
    /// answers a swipe.
    var pageInFront: Bool {
        get { self[PageInFrontKey.self] }
        set { self[PageInFrontKey.self] = newValue }
    }
}

extension View {
    /// A swipe in from the left edge does what this page's Back button does.
    func swipesBack(_ action: @escaping () -> Void) -> some View {
        modifier(SwipesBack(action: action))
    }
}

private struct SwipesBack: ViewModifier {
    @Environment(\.pageInFront) private var inFront
    let action: () -> Void

    func body(content: Content) -> some View {
        content.background { EdgeSwipe(isOn: inFront, action: action).accessibilityHidden(true) }
    }
}

/// Apple's edge swipe comes with a `NavigationStack`, and the app's pages are not
/// in one. This is its recogniser on the whole window's worth of the page.
///
/// The page stays where it is while an arrow follows the finger: these pages open
/// and close without moving, and the one step back is often inside the page, with
/// nothing under it to show.
private struct EdgeSwipe: UIViewRepresentable {
    let isOn: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> EdgeSwipeAnchor { EdgeSwipeAnchor() }

    func updateUIView(_ view: EdgeSwipeAnchor, context: Context) {
        view.action = action
        view.swipe.isEnabled = isOn
    }

    static func dismantleUIView(_ view: EdgeSwipeAnchor, coordinator: ()) { view.detach() }
}

private final class EdgeSwipeAnchor: UIView, UIGestureRecognizerDelegate {
    /// How far the finger has to come for letting go to mean Back.
    private static let enough: CGFloat = 60

    var action: () -> Void = {}
    private(set) lazy var swipe: UIScreenEdgePanGestureRecognizer = {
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
        var next: UIResponder? = self
        while let responder = next, !(responder is UIViewController) { next = responder.next }
        var controller = next as? UIViewController
        while let parent = controller?.parent { controller = parent }
        guard let host = controller?.view, swipe.view !== host else { return }
        detach()
        host.addGestureRecognizer(swipe)
    }

    func detach() {
        swipe.view?.removeGestureRecognizer(swipe)
        arrow.removeFromSuperview()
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
            arrow.come(into: host, at: swipe.location(in: host).y)
        case .changed:
            let now = far >= Self.enough
            if now, !ready { tick.impactOccurred() }
            ready = now
            arrow.follow(min(far / Self.enough, 1), ready: ready)
        case .ended:
            let speed = swipe.velocity(in: host).x
            arrow.leave()
            // A flick counts before it is far; one turned back on does not at all.
            if (ready && speed > -200) || (far > 20 && speed > 600) { action() }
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
