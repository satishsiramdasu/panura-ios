import Foundation

/// Asking a slow NFS server again.
///
/// While it is still connecting, the NFS library inside this libVLC (libnfs
/// 6.0.2) calls every answer that takes longer than about a second too late,
/// whatever time it was given. A NAS waking its disks takes several. libnfs 7
/// has it right; until a VLCKit carries that, asking again is what gets through.
///
/// A server that says no says so at once, and is taken at its word.
enum SlowNFS {
    /// How long a server is given, from the first time it was asked.
    static let patience: TimeInterval = 20

    /// The library looks at its clock once a second, and no sooner.
    private static let tooSoon: TimeInterval = 0.9

    static func ranOut(_ url: URL, askedAt last: Date, now: Date = Date()) -> Bool {
        url.scheme?.lowercased() == "nfs" && now.timeIntervalSince(last) >= tooSoon
    }

    static func deservesAnother(
        _ url: URL, firstAskedAt first: Date, askedAt last: Date, now: Date = Date()
    ) -> Bool {
        ranOut(url, askedAt: last, now: now) && now.timeIntervalSince(first) < patience
    }
}
