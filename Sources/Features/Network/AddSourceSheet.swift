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

/// Add source: what a scan found, then file servers, then playlist servers.
/// The kind is picked and filled in inside the one sheet.
struct AddSourceSheet: View {
    let onDone: () -> Void

    private enum Draft {
        case server(NetworkServer)
        case playlist(IPTVSource)
    }

    @ObservedObject private var scanner = NetworkScanner.shared
    @State private var draft: Draft?
    @State private var password = ""

    var body: some View {
        switch draft {
        case .server(let server):
            NetworkServerForm(
                server: server,
                password: $password,
                onSave: { edited in
                    NetworkServerStore.shared.save(edited, password: password)
                    onDone()
                },
                onCancel: { draft = nil }
            )
        case .playlist(let source):
            IPTVSourceForm(
                source: source,
                password: $password,
                onSave: { edited in
                    IPTVStore.shared.save(edited, password: password)
                    onDone()
                },
                onCancel: { draft = nil }
            )
        case nil:
            picker
        }
    }

    private var picker: some View {
        NavigationStack {
            List {
                Section("On your network") {
                    ForEach(scanner.drives) { drive in
                        row("externaldrive.connected.to.line.below", drive.address, "SMB") {
                            add(.smb, host: drive.address)
                        }
                    }
                    if scanner.hasScanned, !scanner.scanning, scanner.drives.isEmpty {
                        Text("No drives or servers found on this Wi-Fi.")
                            .font(.footnote)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                    scanRow
                }

                Section {
                    row("folder.fill", "SMB", "A Windows share or a NAS") { add(.smb) }
                    row("folder.fill", "FTP", "A router or a media box") { add(.ftp) }
                    row("folder.fill", "SFTP", "SSH file transfer") { add(.sftp) }
                } header: {
                    Text("File servers")
                } footer: {
                    Text("FTPS, NFS · Coming soon")
                }

                Section("Playlist servers") {
                    row("link", "M3U", "A playlist link or file") { add(.m3u) }
                    row("play.tv.fill", "Xtream", "Address, username, password") { add(.xtream) }
                    row("antenna.radiowaves.left.and.right", "Dispatcharr", "Your Dispatcharr server") {
                        add(.dispatcharr)
                    }
                }
            }
            .navigationTitle("Add source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDone)
                }
            }
        }
        .onAppear {
            // Scanned once before: look again by itself, so the list is current.
            if scanner.hasScanned { scanner.scan() }
        }
    }

    /// The same row as everything else in the sheet, with the action's name in
    /// the accent.
    private var scanRow: some View {
        Button { scanner.scan() } label: {
            HStack(spacing: 12) {
                Group {
                    if scanner.scanning {
                        ProgressView()
                    } else {
                        Image(systemName: scanner.hasScanned ? "arrow.clockwise" : "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PanuraTheme.accent)
                    }
                }
                .frame(width: 38, height: 38)
                .background(PanuraTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(scanner.scanning ? "Scanning\u{2026}"
                         : scanner.hasScanned ? "Scan again" : "Scan for drives and servers")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PanuraTheme.accent)
                    Text("Looks for shared drives on this Wi-Fi")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(scanner.scanning)
    }

    private func add(_ scheme: NetworkServer.Scheme, host: String = "") {
        var server = NetworkServer()
        server.scheme = scheme
        server.host = host
        password = ""
        draft = .server(server)
    }

    private func add(_ kind: IPTVSource.Kind) {
        var source = IPTVSource()
        source.kind = kind
        password = ""
        draft = .playlist(source)
    }

    private func row(
        _ glyph: String, _ title: String, _ hint: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                label(glyph, title, hint)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func label(_ glyph: String, _ title: String, _ hint: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: glyph)
                .font(.system(size: 16))
                .foregroundStyle(PanuraTheme.accent)
                .frame(width: 38, height: 38)
                .background(PanuraTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PanuraTheme.onSurface)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
        }
    }
}
