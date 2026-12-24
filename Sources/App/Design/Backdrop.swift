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

    var body: some View {
        if look.flat {
            PanuraTheme.background.ignoresSafeArea()
        } else {
            GeometryReader { geo in
                // Drawn for the whole window and cut to this page, so the light
                // does not jump where a page ends and the banner begins.
                let window = ScreenEdges.window?.bounds.size ?? geo.size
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
                            y: (ScreenEdges.insets.top + 30) / max(window.height, 1)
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

/// The app's window, and what it keeps clear: the notch, the home indicator.
@MainActor
enum ScreenEdges {
    static var window: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    static var insets: UIEdgeInsets { window?.safeAreaInsets ?? .zero }
}

extension View {
    /// Lies on the app's backdrop.
    func pageBackdrop() -> some View { background(Backdrop()) }
}
