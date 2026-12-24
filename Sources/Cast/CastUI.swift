import SwiftUI
import GoogleCast

/// Material's `connected_tv` (sharp), drawn: a TV on a stand with the cast
/// waves inside its lower-left corner.
///
/// The app's one cast icon, in every place casting appears — header, detection
/// bar, sheet, picker, device rows — and the same mark Android uses
/// (`PanuraIcons.ConnectedTv`), so a screenshot from either phone shows the
/// same button. It is drawn rather than borrowed because SF Symbols has no cast
/// glyph and the Cast SDK's button hides itself when no device is around, which
/// is exactly when the user needs to see it.
///
/// It says both things a TV icon alone cannot: this is a television, and
/// something is being sent to it. `connected` lights the screen.
struct CastMark: View {
    var connected = false
    /// Stroke weight at the 24pt reference size; scales with the frame.
    var weight: CGFloat = 2

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 24
            let line = weight * u
            // Sharp, as in the sharp variant — square corners throughout.
            let screen = CGRect(x: 1 * u, y: 3 * u, width: 22 * u, height: 16 * u)
            let inner = screen.insetBy(dx: line, dy: line)
            // The waves start from the inside of the lower-left corner.
            let corner = CGPoint(x: inner.minX + 2 * u, y: inner.maxY - 2 * u)

            ZStack(alignment: .topLeading) {
                if connected {
                    Rectangle()
                        .frame(width: inner.width, height: inner.height)
                        .opacity(0.28)
                        .offset(x: inner.minX, y: inner.minY)
                }

                Rectangle()
                    .strokeBorder(style: StrokeStyle(lineWidth: line))
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: screen.minX, y: screen.minY)

                // The stand, which is what makes this a television rather than
                // a window.
                Rectangle()
                    .frame(width: 8 * u, height: line)
                    .offset(x: 8 * u, y: screen.maxY)

                // Innermost wave: solid, as in the original.
                Path { path in
                    path.move(to: corner)
                    path.addArc(
                        center: corner, radius: 3 * u,
                        startAngle: .degrees(-90), endAngle: .degrees(0),
                        clockwise: false
                    )
                    path.closeSubpath()
                }

                ForEach([CGFloat(5.2), CGFloat(8.2)], id: \.self) { radius in
                    Path { path in
                        path.addArc(
                            center: corner, radius: radius * u,
                            startAngle: .degrees(-90), endAngle: .degrees(0),
                            clockwise: false
                        )
                    }
                    .stroke(style: StrokeStyle(lineWidth: line, lineCap: .butt))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Material's `cast`, drawn to its own geometry — the Chromecast glyph itself.
///
/// Not the same mark as ``CastMark``, and the difference is the point.
/// ``CastMark`` is `connected_tv`: square corners, a stand, waves *inside* a
/// closed screen. It is the app's own cast button, matched deliberately to
/// Android's `PanuraIcons.ConnectedTv` so a screenshot from either phone shows
/// the same control. This one is the icon Google publishes for Chromecast:
/// rounded corners, no stand, and the lower-left corner of the frame left open
/// with the waves standing in the gap.
///
/// So it is used for Chromecast device rows and nothing else. A row naming
/// someone's Chromecast should carry the mark printed on the box, while the
/// button that starts casting stays ours.
///
/// Transcribed from the 24dp path rather than approximated with strokes: the
/// outline is a filled shape of varying implied weight, and stroking a rounded
/// rectangle with two spans missing does not reproduce it.
struct ChromecastMark: View {
    var connected = false

    /// Scales a 24dp coordinate.
    ///
    /// A static method, not a local `func`: a `@ViewBuilder` closure rejects a
    /// declaration outright, and a static one also captures nothing from the
    /// escaping `GeometryReader` closure it is called inside.
    private static func p(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat) -> CGPoint {
        CGPoint(x: x * u, y: y * u)
    }

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 24

            Path { path in
                // The frame: an open rounded rectangle. The left edge stops at
                // y=8 and the bottom edge at x=14, which is the gap the waves
                // occupy.
                path.move(to: Self.p(21, 3, u))
                path.addLine(to: Self.p(3, 3, u))
                path.addCurve(to: Self.p(1, 5, u), control1: Self.p(1.9, 3, u), control2: Self.p(1, 3.9, u))
                path.addLine(to: Self.p(1, 8, u))
                path.addLine(to: Self.p(3, 8, u))
                path.addLine(to: Self.p(3, 5, u))
                path.addLine(to: Self.p(21, 5, u))
                path.addLine(to: Self.p(21, 19, u))
                path.addLine(to: Self.p(14, 19, u))
                path.addLine(to: Self.p(14, 21, u))
                path.addLine(to: Self.p(21, 21, u))
                path.addCurve(to: Self.p(23, 19, u), control1: Self.p(22.1, 21, u), control2: Self.p(23, 20.1, u))
                path.addLine(to: Self.p(23, 5, u))
                path.addCurve(to: Self.p(21, 3, u), control1: Self.p(23, 3.9, u), control2: Self.p(22.1, 3, u))
                path.closeSubpath()

                // Innermost wave: a solid corner, as in the original.
                path.move(to: Self.p(1, 18, u))
                path.addLine(to: Self.p(1, 21, u))
                path.addLine(to: Self.p(4, 21, u))
                path.addCurve(to: Self.p(1, 18, u), control1: Self.p(4, 19.34, u), control2: Self.p(2.66, 18, u))
                path.closeSubpath()

                path.move(to: Self.p(1, 14, u))
                path.addLine(to: Self.p(1, 16, u))
                path.addCurve(to: Self.p(6, 21, u), control1: Self.p(3.76, 16, u), control2: Self.p(6, 18.24, u))
                path.addLine(to: Self.p(8, 21, u))
                path.addCurve(to: Self.p(1, 14, u), control1: Self.p(8, 17.13, u), control2: Self.p(4.87, 14, u))
                path.closeSubpath()

                path.move(to: Self.p(1, 10, u))
                path.addLine(to: Self.p(1, 12, u))
                path.addCurve(to: Self.p(10, 21, u), control1: Self.p(5.97, 12, u), control2: Self.p(10, 16.03, u))
                path.addLine(to: Self.p(12, 21, u))
                path.addCurve(to: Self.p(1, 10, u), control1: Self.p(12, 14.92, u), control2: Self.p(7.07, 10, u))
                path.closeSubpath()
            }
            .overlay(alignment: .topLeading) {
                // `cast_connected` fills the screen and leaves the waves alone.
                if connected {
                    Rectangle()
                        .frame(width: 14 * u, height: 10 * u)
                        .offset(x: 5 * u, y: 7 * u)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The app's cast control, top-right on every screen — the same slot and the
/// same job as Android's toolbar cast icon.
///
/// Deliberately not the SDK's `GCKUICastButton`: that one knows about Chromecast
/// and nothing else, so on a phone linked to a Panura TV it showed "not
/// connected" while a cast was running — and it hides itself entirely when no
/// Cast device is around. This reflects whichever path is up and opens the
/// screen that can act on it — the controls when something is actually playing,
/// the picker when nothing is.
struct CastToolbarButton: View {
    @EnvironmentObject private var cast: CastManager
    @ObservedObject private var panura = PanuraCastManager.shared

    private var connected: Bool { cast.isConnected || panura.isTVConnected }
    /// Something is on the TV right now, so the remote is the useful screen.
    private var playing: Bool { panura.isCasting }

    var body: some View {
        Button {
            if playing { CastPicker.shared.openControls() } else { CastPicker.shared.open() }
        } label: {
            CastMark(connected: connected)
                .frame(width: 23, height: 23)
                .foregroundStyle(connected ? PanuraTheme.accent : PanuraTheme.onSurface)
                // Says "trying", without a second glyph: the phone is
                // discoverable but no TV has answered yet.
                .opacity(!connected && panura.isAdvertising ? 0.55 : 1)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(connected ? "Playing on TV — open controls" : "Play on TV")
    }
}
