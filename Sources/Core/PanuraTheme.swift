import SwiftUI

/// The app's palette, ported value for value from Android's
/// `core/ui/theme/Color.kt` — amber on near-black.
///
/// iOS had a purple accent of its own, which made the two apps look like
/// different products; every hex here is the one Android ships.
///
/// **Dark only, by design.** Android's light scheme exists but the app is not
/// what it is in it, and the launch screen, the player and every surface below
/// are built for this one. `PanuraApp` forces `.dark` and `Info.plist` declares
/// `UIUserInterfaceStyle: Dark`, so nothing here has a light value.
///
/// Material's own names are kept — `surfaceContainer`, `onSurfaceVariant`,
/// `accentSoft` for `secondaryContainer` — because the Android side is the
/// reference, and a renamed token is one more thing to translate when comparing
/// the same screen on two phones.
enum PanuraTheme {
    // MARK: brand

    /// Amber 700. What everything selected, active or tappable wears.
    static let accent = Color(hex: 0xFFB300)
    static let onAccent = Color(hex: 0x3D2000)
    static let accentContainer = Color(hex: 0x302F2C)
    static let onAccentContainer = Color(hex: 0xFFC857)

    /// What marks "here" on a chip or a cell: a neutral step up, with the accent
    /// in the words. A brown fill belonged to neither the page nor the mark.
    static let accentSoft = Color(hex: 0x302F2C)
    static let onAccentSoft = Color(hex: 0xFFC857)

    // MARK: surfaces
    //
    // Two sets, by how dark the app is set to be (`Look`).

    static var background: Color { Look.darkest ? Darkest.background : Dark.background }
    static let onBackground = Color.white
    static var surface: Color { background }
    static let onSurface = onBackground
    /// Inputs and inert wells.
    static let surfaceVariant = Color(hex: 0x1C1C1A)
    /// Secondary text. White at 60% on Android, not a grey.
    static let onSurfaceVariant = Color.white.opacity(0.6)
    /// Bars, panels and pop-ups.
    static var surfaceContainer: Color { Look.darkest ? Darkest.container : Dark.container }
    static var surfaceContainerHigh: Color { Look.darkest ? Darkest.high : Dark.high }
    static var surfaceContainerHighest: Color { Look.darkest ? Darkest.highest : Dark.highest }
    static let outline = Color(hex: 0x6C6B67)
    static let outlineVariant = Color(hex: 0x353431)

    private enum Darkest {
        static let background = Color(hex: 0x000000)
        static let container = Color(hex: 0x121212)
        static let high = Color(hex: 0x1A1A1A)
        static let highest = Color(hex: 0x222222)
    }

    private enum Dark {
        static let background = Color(hex: 0x0F0F0E)
        static let container = Color(hex: 0x181817)
        static let high = Color(hex: 0x1E1E1D)
        static let highest = Color(hex: 0x252524)
    }

    // MARK: status

    static let error = Color(hex: 0xFF8A80)
    /// Sizes, durations — information rather than a verdict. Material's
    /// tertiary, so it reads as distinct from the accent beside it.
    static let tertiary = Color(hex: 0xCCBE90)
    /// A probe that came back alive.
    static let success = Color(hex: 0x81C784)

    // MARK: incognito

    /// Android repaints the whole browser violet in private mode. iOS tints the
    /// pill and the menu's private row with the same values rather than swapping
    /// a scheme — the browser is one screen here, not a nav graph.
    static let incognito = Color(hex: 0xC7A9FF)
    static let incognitoContainer = Color(hex: 0x3B1F7A)
    static let incognitoSurface = Color(hex: 0x241F30)
    /// Bars and fields in private mode — one step up from `incognitoSurface`,
    /// the same relationship `surfaceContainer` has to `background`.
    static let incognitoSurfaceHigh = Color(hex: 0x2E2740)

    // MARK: shape

    static let cornerLarge: CGFloat = 28
    static let cornerMedium: CGFloat = 16
}

extension Color {
    /// `0xFFB300` → the colour, so an Android hex can be pasted as written.
    init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(UIColor(hex: hex, alpha: alpha))
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
