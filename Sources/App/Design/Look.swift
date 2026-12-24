import SwiftUI
import UIKit

/// How dark the app is. There is no light one: the mark and the channel logos
/// are drawn for a dark page.
enum AppColors: String, CaseIterable, Identifiable {
    /// Black all the way down.
    case darkest
    case dark

    var id: String { rawValue }

    var title: String { self == .darkest ? "Darkest" : "Dark" }
}

/// How the app is drawn, chosen in Settings: how dark, and in glass or plain.
/// The same two choices as Android.
///
/// `PanuraTheme` reads the values from here without observing anything, so a
/// screen that must follow a change while it is open observes `shared`; the
/// rest are rebuilt by `RootTabView`.
@MainActor
final class Look: ObservableObject {
    static let shared = Look()

    @Published var colors: AppColors {
        didSet {
            Look.darkest = colors == .darkest
            UserDefaults.standard.set(colors.rawValue, forKey: Look.colorsKey)
        }
    }

    /// Plain surfaces in place of glass, its light and its shadows.
    @Published var flat: Bool {
        didSet { UserDefaults.standard.set(flat, forKey: Look.flatKey) }
    }

    /// Changes with either choice.
    var key: String { "\(colors.rawValue)-\(flat)" }

    nonisolated private static let colorsKey = "look.colors"
    nonisolated private static let flatKey = "look.flat"

    /// For `PanuraTheme`, which is read from everywhere.
    nonisolated(unsafe) private(set) static var darkest = storedColors() == .darkest

    nonisolated private static func storedColors() -> AppColors {
        UserDefaults.standard.string(forKey: colorsKey).flatMap(AppColors.init(rawValue:)) ?? .darkest
    }

    /// A phone with little to spare starts plain: 2 GB is an iPhone 8.
    nonisolated private static var modestDevice: Bool {
        ProcessInfo.processInfo.physicalMemory < 2_500_000_000
    }

    /// What the app was new with.
    func reset() {
        colors = .darkest
        flat = Look.modestDevice
    }

    private init() {
        colors = Look.storedColors()
        flat = UserDefaults.standard.object(forKey: Look.flatKey) as? Bool ?? Look.modestDevice
    }
}
