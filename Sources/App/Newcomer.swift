import Foundation

/// Somebody who has installed Panura and not played anything yet. Home shows
/// them a film to try, and no ad.
enum Newcomer {
    private static let newKey = "home_newcomer"
    private static let castKey = "home_ever_cast"

    static var isNew: Bool { UserDefaults.standard.bool(forKey: newKey) }

    /// A video has gone to a TV from here, so the way to one is known.
    static var everCast: Bool { UserDefaults.standard.bool(forKey: castKey) }

    static func arrive() { UserDefaults.standard.set(true, forKey: newKey) }

    /// The player opened, or a video went to a TV: they know their way now.
    static func hasPlayed() {
        if isNew { UserDefaults.standard.set(false, forKey: newKey) }
    }

    static func hasCast() {
        hasPlayed()
        if !everCast { UserDefaults.standard.set(true, forKey: castKey) }
    }
}
