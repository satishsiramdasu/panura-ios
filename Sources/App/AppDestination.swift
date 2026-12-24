import SwiftUI

/// The sections that take turns in front. Everything else is a page over them.
enum AppDestination: Hashable {
    case home
    /// The browser.
    case web
    /// This device's videos.
    case videos
    /// A source you signed in to: a playlist, or a file server.
    case ftp
}

private struct DestinationIsActiveKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Whether this section is the one in front. They all stay alive behind it.
    var destinationIsActive: Bool {
        get { self[DestinationIsActiveKey.self] }
        set { self[DestinationIsActiveKey.self] = newValue }
    }
}
