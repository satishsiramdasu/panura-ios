import CryptoKit
import Foundation

/// Which show a video belongs to, and what comes after it.
///
/// Whoever lists a show (a playlist, a server folder) hands its episodes over
/// with `offer` just before playing one; the player asks `queue(for:)` about
/// the address it was given. That is why Continue Watching and Watch History
/// get their next episode too, without knowing anything about shows.
///
/// Nothing reaches the disk until an episode has really been watched (`keep`),
/// and then only web addresses: a file server's says who signs in to it.
@MainActor
final class ShowQueues {
    static let shared = ShowQueues()

    private static let limit = 30

    private let folder: URL
    /// Oldest first; the one offered last wins when several list an address.
    private var queues: [ShowQueue]
    /// Written down as they are now; the player asks every few seconds.
    private var kept: Set<String> = []

    init(folder: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.folder = folder ?? base.appendingPathComponent("shows", isDirectory: true)
        queues = Self.files(in: self.folder).reversed().compactMap { file in
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ShowQueue.self, from: $0) }
        }
    }

    func offer(_ queue: ShowQueue?) {
        guard let queue else { return }
        queues.removeAll { $0.key == queue.key }
        queues.append(queue)
        kept.remove(queue.key)
    }

    /// The show `url` is an episode of.
    func queue(for url: String) -> ShowQueue? {
        queues.last { $0.index(of: url) != nil }
    }

    /// Remember this show for the next launch.
    func keep(_ key: String) {
        guard !kept.contains(key), let queue = queues.last(where: { $0.key == key }),
              queue.episodes.allSatisfy({ $0.url.lowercased().hasPrefix("http") }),
              let data = try? JSONEncoder().encode(queue)
        else { return }
        let name = Insecure.MD5.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? data.write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)) != nil
        else { return }
        kept.insert(key)
        for old in Self.files(in: folder).dropFirst(Self.limit) { try? FileManager.default.removeItem(at: old) }
    }

    /// Newest first.
    private static func files(in folder: URL) -> [URL] {
        let key = URLResourceKey.contentModificationDateKey
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key])) ?? []
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast
        }
        return found.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }
}
