import SwiftUI
import Network

/// A machine that answered on SMB's port: a NAS, a router's drive, a PC.
struct FoundDrive: Identifiable, Hashable {
    let address: String
    var id: String { address }
}

/// Finds file servers on the local subnet by knocking on port 445.
@MainActor
final class NetworkScanner: ObservableObject {
    static let shared = NetworkScanner()

    @Published private(set) var scanning = false
    @Published private(set) var drives: [FoundDrive] = []
    @Published private(set) var hasScanned = UserDefaults.standard.bool(forKey: "network_scanned")

    private init() {}

    /// Nothing looks around the network until somebody has pressed Scan once.
    func scan() {
        guard !scanning else { return }
        scanning = true
        hasScanned = true
        UserDefaults.standard.set(true, forKey: "network_scanned")
        Task {
            let found = await Self.sweep()
            drives = found.map { FoundDrive(address: $0) }
            scanning = false
        }
    }

    private nonisolated static func sweep() async -> [String] {
        guard let own = localAddress() else { return [] }
        let parts = own.split(separator: ".")
        guard parts.count == 4 else { return [] }
        let prefix = parts.prefix(3).joined(separator: ".")
        let all = (1...254).map { "\(prefix).\($0)" }.filter { $0 != own }
        var found: [String] = []
        for start in stride(from: 0, to: all.count, by: 48) {
            let batch = all[start..<min(start + 48, all.count)]
            await withTaskGroup(of: String?.self) { group in
                for ip in batch {
                    group.addTask { await answers(ip) ? ip : nil }
                }
                for await hit in group {
                    if let hit { found.append(hit) }
                }
            }
        }
        return found.sorted {
            (Int($0.split(separator: ".").last ?? "") ?? 0) < (Int($1.split(separator: ".").last ?? "") ?? 0)
        }
    }

    private nonisolated static func answers(_ ip: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(ip), port: 445, using: .tcp)
            let once = Once(connection: connection, continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.finish(true)
                case .failed, .cancelled: once.finish(false)
                default: break
                }
            }
            let queue = DispatchQueue.global(qos: .userInitiated)
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 0.8) { once.finish(false) }
        }
    }

    /// A continuation may be resumed once, and three things race to do it.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private let connection: NWConnection

        init(connection: NWConnection, continuation: CheckedContinuation<Bool, Never>) {
            self.connection = connection
            self.continuation = continuation
        }

        func finish(_ result: Bool) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            guard let pending else { return }
            connection.stateUpdateHandler = nil
            connection.cancel()
            pending.resume(returning: result)
        }
    }

    /// This device's IPv4 address on Wi-Fi.
    private nonisolated static func localAddress() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        var cursor = head
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: current.pointee.ifa_name) == "en0"
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address, socklen_t(address.pointee.sa_len),
                &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }
            return String(cString: host)
        }
        return nil
    }
}
