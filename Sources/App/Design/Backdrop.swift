import SwiftUI

/// The colour of the light in the backdrop: the accent, or violet while
/// browsing is private.
private struct BackdropGlowKey: EnvironmentKey {
    static let defaultValue = PanuraTheme.accent
}

extension EnvironmentValues {
    var backdropGlow: Color {
        get { self[BackdropGlowKey.self] }
        set { self[BackdropGlowKey.self] = newValue }
    }
}

/// What every page lies on: light from the app's mark at the top, a fainter one
/// rising from the foot, and near black between them where the pictures are.
/// One plain colour in the flat look.
///
/// It fills the screen whatever the page's own size, so the light is in the same
/// place on all of them.
struct Backdrop: View {
    @ObservedObject private var look = Look.shared
    @Environment(\.backdropGlow) private var glow
    @Environment(\.screenEdges) private var edges

    var body: some View {
        if look.flat {
            PanuraTheme.background.ignoresSafeArea()
        } else {
            GeometryReader { geo in
                // Drawn for the whole window and cut to this page, so the light
                // does not jump where a page ends and the banner begins.
                let window = edges.size == .zero ? geo.size : edges.size
                // By the longer side, so a phone on its side is lit as far.
                let reach = max(window.width, window.height, 1)
                ZStack {
                    LinearGradient(
                        stops: [
                            .init(color: PanuraTheme.surfaceContainer, location: 0),
                            .init(color: PanuraTheme.background, location: 0.45),
                            .init(color: .black, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    RadialGradient(
                        stops: Self.light(glow, 0.17),
                        center: UnitPoint(
                            x: 33 / max(window.width, 1),
                            y: (edges.top + 30) / max(window.height, 1)
                        ),
                        startRadius: 0, endRadius: reach * 0.60
                    )
                    RadialGradient(
                        stops: Self.light(glow, 0.16),
                        center: UnitPoint(x: 0.5, y: 1 + reach * 0.08 / max(window.height, 1)),
                        startRadius: 0, endRadius: reach * 0.42
                    )
                }
                .frame(width: window.width, height: window.height)
                .offset(x: -geo.frame(in: .global).minX, y: -geo.frame(in: .global).minY)
            }
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// Falls away fast and ends slowly: an even fade shows a rim where it stops.
    private static func light(_ color: Color, _ alpha: Double) -> [Gradient.Stop] {
        let steps: [(CGFloat, Double)] = [
            (0, 1), (0.15, 0.74), (0.3, 0.51), (0.5, 0.26), (0.7, 0.09), (0.85, 0.02), (1, 0),
        ]
        return steps.map { Gradient.Stop(color: color.opacity(alpha * $0.1), location: $0.0) }
    }
}

/// The size of the window, and what it keeps clear at its ends: the notch, the
/// home indicator.
///
/// Measured by `measuresScreen` and handed down, because a view must not ask the
/// window for this while it is being drawn: the window answers by laying itself
/// out again, in the middle of that very drawing, and the view that asked is
/// never told of a change again. The whole app once stood still on Home for it.
struct ScreenEdges: Equatable {
    var size = CGSize.zero
    var top: CGFloat = 0
    var bottom: CGFloat = 0
}

private struct ScreenEdgesKey: EnvironmentKey {
    static let defaultValue = ScreenEdges()
}

extension EnvironmentValues {
    /// Zero until the screen has been measured, on its first appearance.
    var screenEdges: ScreenEdges {
        get { self[ScreenEdgesKey.self] }
        set { self[ScreenEdgesKey.self] = newValue }
    }
}

private struct MeasuredScreen: ViewModifier {
    @State private var edges = ScreenEdges()

    func body(content: Content) -> some View {
        content
            .environment(\.screenEdges, edges)
            .background {
                GeometryReader { geo in
                    let clear = geo.safeAreaInsets
                    let now = ScreenEdges(
                        size: CGSize(
                            width: geo.size.width + clear.leading + clear.trailing,
                            height: geo.size.height + clear.top + clear.bottom
                        ),
                        top: clear.top, bottom: clear.bottom
                    )
                    Color.clear
                        .onAppear { edges = now }
                        .onChange(of: now) { edges = $0 }
                }
                // The keyboard is not an edge of the screen.
                .ignoresSafeArea(.keyboard)
                .accessibilityHidden(true)
            }
    }
}

/// The app's window, for a moment when something happened. Never while a view is
/// being drawn: see `ScreenEdges`.
@MainActor
enum AppWindow {
    static var current: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }
}

extension View {
    /// For whatever fills a window of its own: the app, and the player over it.
    func measuresScreen() -> some View { modifier(MeasuredScreen()) }

    /// Lies on the app's backdrop.
    func pageBackdrop() -> some View { background(Backdrop()) }
}
