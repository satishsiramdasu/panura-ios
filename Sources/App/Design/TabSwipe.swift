import SwiftUI
import UIKit

extension View {
    /// A sideways swipe on this, the list under a page's `GlassTabs`, goes to the
    /// tab beside the one shown. `extra` is what stands on the bar, as for
    /// `FloatingPage`: a finger down there means that, and not the list.
    func swipesTabs(
        _ selected: Int, of count: Int, extra: CGFloat = 0, onSelect: @escaping (Int) -> Void
    ) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(SwipesTabs(selected: selected, count: count, extra: extra, onSelect: onSelect))
    }

    /// The same over a row that goes sideways itself. The swipe is the row's until
    /// it has come to its end: only one that starts there goes to the tab beside.
    func swipesTabsPastRow(
        _ selected: Int, of count: Int, extra: CGFloat = 0, onSelect: @escaping (Int) -> Void
    ) -> some View {
        modifier(SwipesTabs(selected: selected, count: count, extra: extra, pastRow: true, onSelect: onSelect))
    }
}

/// The list gives a little with the finger, and the next one comes in from the
/// side it was pulled from.
private struct SwipesTabs: ViewModifier {
    @Environment(\.pageLevel) private var level
    @Environment(\.playingCardShown) private var playing
    @Environment(\.barFoot) private var foot
    let selected: Int
    let count: Int
    let extra: CGFloat
    var pastRow = false
    let onSelect: (Int) -> Void

    @State private var shift: CGFloat = 0
    @State private var strength = 1.0

    func body(content: Content) -> some View {
        content
            .offset(x: shift)
            .opacity(strength)
            .background {
                if count > 1 {
                    SideSwipe(
                        foot: BarMetrics.under(foot: foot, playing: playing) + extra,
                        pastRow: pastRow,
                        // Pages stay alive under the one in front.
                        isOn: { level == nil || level == PageLevel.front },
                        onMove: { far in shift = far * (hasTab(far < 0 ? 1 : -1) ? 0.35 : 0.1) },
                        onEnd: { step in if step != 0, hasTab(step) { go(step) } else { settle() } }
                    )
                    .accessibilityHidden(true)
                }
            }
    }

    private func hasTab(_ step: Int) -> Bool { (0..<count).contains(selected + step) }

    private func go(_ step: Int) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            onSelect(selected + step)
            shift = CGFloat(step) * 48
            strength = 0
        }
        // Once the new list is there to be moved.
        DispatchQueue.main.async { settle() }
    }

    private func settle() {
        withAnimation(.easeOut(duration: 0.2)) {
            shift = 0
            strength = 1
        }
    }
}

/// Apple's own recogniser, as for the swipe back: a SwiftUI drag leaves the button
/// under the finger pressed, and a swipe that began on a film would open it.
private struct SideSwipe: UIViewRepresentable {
    let foot: CGFloat
    let pastRow: Bool
    let isOn: @MainActor () -> Bool
    /// How far the finger has come, left of where it began being less than nothing.
    let onMove: @MainActor (CGFloat) -> Void
    /// 1 for the next tab, -1 for the one before, 0 for neither.
    let onEnd: @MainActor (Int) -> Void

    func makeUIView(context: Context) -> SideSwipeAnchor { SideSwipeAnchor() }

    func updateUIView(_ view: SideSwipeAnchor, context: Context) {
        view.foot = foot
        view.pastRow = pastRow
        view.isOn = isOn
        view.onMove = onMove
        view.onEnd = onEnd
    }

    static func dismantleUIView(_ view: SideSwipeAnchor, coordinator: ()) { view.detach() }
}

private final class SideSwipeAnchor: UIView, UIGestureRecognizerDelegate {
    /// How far the finger has to come for letting go to mean another tab.
    private static let enough: CGFloat = 60

    var foot: CGFloat = 0
    var pastRow = false
    /// The row under the finger.
    private weak var row: UIScrollView?
    var isOn: @MainActor () -> Bool = { false }
    var onMove: @MainActor (CGFloat) -> Void = { _ in }
    var onEnd: @MainActor (Int) -> Void = { _ in }

    private lazy var swipe: UIPanGestureRecognizer = {
        let swipe = UIPanGestureRecognizer(target: self, action: #selector(moved))
        swipe.maximumNumberOfTouches = 1
        swipe.delegate = self
        return swipe
    }()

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

    func detach() { swipe.view?.removeGestureRecognizer(swipe) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        row = pastRow ? rowUnder(touch.view) : nil
        // The bar stands on the page's end, which a row need not reach.
        guard bounds.contains(touch.location(in: self)), let host = swipe.view else { return false }
        return touch.location(in: host).y < host.bounds.maxY - foot && isOn()
    }

    /// The page scrolls too, and is taller than this.
    private func rowUnder(_ view: UIView?) -> UIScrollView? {
        var next = view
        while let view = next {
            if let row = view as? UIScrollView, row.bounds.height <= bounds.height + 1 { return row }
            next = view.superview
        }
        return nil
    }

    /// The row bounces at its end, and would take the swipe for that.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        row.map { $0.panGestureRecognizer === otherGestureRecognizer } ?? false
    }

    /// Clearly sideways, or it is the list being scrolled by a thumb that turns.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let speed = swipe.velocity(in: self)
        guard abs(speed.x) > abs(speed.y) * 1.5 else { return false }
        guard let row else { return true }
        let place = row.contentOffset.x, edges = row.adjustedContentInset
        return speed.x < 0
            ? place >= row.contentSize.width + edges.right - row.bounds.width - 1
            : place <= 1 - edges.left
    }

    @objc private func moved() {
        let far = swipe.translation(in: self).x
        switch swipe.state {
        case .began, .changed:
            onMove(far)
        case .ended:
            let speed = swipe.velocity(in: self).x * (far < 0 ? -1 : 1)
            // A flick counts before it is far; one turned back on does not at all.
            let goes = (abs(far) >= Self.enough && speed > -200) || (abs(far) > 20 && speed > 500)
            onEnd(goes ? (far < 0 ? 1 : -1) : 0)
        default:
            onEnd(0)
        }
    }
}
