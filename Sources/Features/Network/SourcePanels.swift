import SwiftUI

/// The small print under a panel's fields.
private struct PanelNote: View {
    let text: String
    var tint = PanuraTheme.onSurfaceVariant

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

/// A playlist's name, address and sign-in.
struct PlaylistFields: View {
    @Binding var source: IPTVSource
    @Binding var password: String

    var body: some View {
        VStack(spacing: 10) {
            PanelField(label: "Name", text: $source.name, prompt: "What you want to call it")
            if source.kind.usesXtream {
                PanelField(label: "Server", text: $source.host, prompt: "http://example.com:8080", keyboard: .URL)
                PanelField(label: "Username", text: $source.username, content: .username)
                PanelField(label: "Password", text: $password, secure: true, content: .password)
                PanelNote(text: source.kind.help)
            } else {
                PanelField(
                    label: "M3U address", text: $source.address, prompt: "https://example.com/list.m3u",
                    keyboard: .URL
                )
                PanelNote(text: "The whole address your provider sent, username and password included.")
            }
            PanelNote(text: "Panura supplies no channels and cannot help with a subscription. The playlist and everything in it belong to whoever sent it to you.")
        }
    }
}

/// A file server's name, address and sign-in: every kind asks the same things.
struct ServerFields: View {
    @Binding var server: NetworkServer
    @Binding var password: String

    var body: some View {
        VStack(spacing: 10) {
            PanelField(label: "Name", text: $server.name, prompt: "What you want to call it")
            PanelField(label: "Address", text: $server.host, prompt: "192.168.1.10", keyboard: .URL)
            PanelField(
                label: "Port", text: port, prompt: "Blank for \(server.scheme.defaultPort)", keyboard: .numberPad
            )
            PanelField(
                label: place, text: $server.path, prompt: server.scheme == .nfs ? "/volume1/video" : "/"
            )
            if server.scheme.signsIn {
                PanelField(label: "Username", text: $server.user, prompt: "Blank for a guest", content: .username)
                PanelField(label: "Password", text: $password, secure: true, content: .password)
                PanelNote(text: "The password is kept in the iOS keychain on this device.")
            } else {
                PanelNote(text: "NFS has no password: the server decides by this device's address. It may need \"non-privileged ports\" allowed in its NFS settings.")
            }
        }
    }

    private var place: String {
        switch server.scheme {
        case .smb: return "Share or folder"
        case .nfs: return "Export path"
        case .sftp, .ftp: return "Folder to start in"
        }
    }

    private var port: Binding<String> {
        Binding(
            get: { server.port.map(String.init) ?? "" },
            set: { server.port = Int($0.filter(\.isNumber).prefix(5)) }
        )
    }
}

private extension NetworkServer {
    var isComplete: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Where a video can come from besides this device: what answers on the network,
/// then every kind there is. Choosing one asks for its address.
struct AddSourcePanel: View {
    @Environment(\.closePanel) private var close
    @ObservedObject private var scanner = NetworkScanner.shared
    @State private var server: NetworkServer?
    @State private var playlist: IPTVSource?
    @State private var password = ""
    /// The new playlist being tried, and what was wrong with it.
    @State private var trying: Task<Void, Never>?
    @State private var problem: String?

    var body: some View {
        content.onDisappear { trying?.cancel() }
    }

    @ViewBuilder
    private var content: some View {
        if server != nil {
            FloatingPanel(title: "\(server?.scheme.label ?? "") server", note: server?.scheme.detail, onBack: back) {
                ServerFields(server: bound($server, NetworkServer()), password: $password)
                PanelButton(text: "Save", enabled: server?.isComplete == true) {
                    if let server { NetworkServerStore.shared.save(server, password: password) }
                    close(nil)
                }
                .padding(.top, 4)
            }
        } else if playlist != nil {
            FloatingPanel(title: "\(playlist?.kind.label ?? "") playlist", note: playlist?.kind.detail, onBack: back) {
                PlaylistFields(source: bound($playlist, IPTVSource()), password: $password)
                    .disabled(trying != nil)
                if let problem { PanelNote(text: problem, tint: PanuraTheme.error) }
                PanelButton(
                    text: trying == nil ? "Save" : "Checking…",
                    enabled: playlist?.isComplete == true && trying == nil, busy: trying != nil, action: tryPlaylist
                )
                .padding(.top, 4)
            }
        } else {
            FloatingPanel(title: "Add source") { kinds }
        }
    }

    @ViewBuilder
    private var kinds: some View {
        heading("On your network")
        ForEach(scanner.drives) { drive in
            PanelAction(text: drive.address, icon: "externaldrive.connected.to.line.below", note: "SMB") {
                add(.smb, host: drive.address)
            }
        }
        if scanner.hasScanned, !scanner.scanning, scanner.drives.isEmpty {
            PanelNote(text: "No drives or servers found on this Wi-Fi.")
        }
        PanelButton(
            text: scanner.scanning ? "Scanning" : scanner.hasScanned ? "Scan again" : "Scan for drives and servers",
            enabled: !scanner.scanning, busy: scanner.scanning
        ) { scanner.scan() }
            // Scanned once before: look again by itself, so the list is current.
            .onAppear { if scanner.hasScanned { scanner.scan() } }

        heading("Playlist servers")
        PanelAction(text: "M3U", icon: "link", note: "A playlist link") { add(.m3u) }
        PanelAction(text: "Xtream", icon: "play.tv", note: "Address, username, password") { add(.xtream) }
        PanelAction(text: "Dispatcharr", icon: "antenna.radiowaves.left.and.right", note: "Your Dispatcharr server") {
            add(.dispatcharr)
        }

        heading("File servers")
        PanelAction(text: "SMB", icon: "folder", note: "A Windows share or a NAS") { add(.smb) }
        PanelAction(text: "FTP", icon: "folder", note: "A router or a media box") { add(.ftp) }
        PanelAction(text: "SFTP", icon: "folder", note: "SSH file transfer") { add(.sftp) }
        PanelAction(text: "NFS", icon: "folder", note: "A NAS or a Linux export") { add(.nfs) }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, 8)
    }

    private func bound<Value>(_ value: Binding<Value?>, _ empty: Value) -> Binding<Value> {
        Binding(get: { value.wrappedValue ?? empty }, set: { value.wrappedValue = $0 })
    }

    /// Asked before it is saved: a card on Home that cannot open is one more
    /// thing to work out how to remove.
    private func tryPlaylist() {
        guard let playlist, trying == nil else { return }
        Keyboard.dismiss()
        problem = nil
        trying = Task {
            let found = await IPTVStore.shared.add(playlist, password: password)
            guard !Task.isCancelled else { return }
            trying = nil
            problem = found
            if found == nil { close(nil) }
        }
    }

    private func back() {
        trying?.cancel()
        trying = nil
        problem = nil
        server = nil
        playlist = nil
        password = ""
    }

    private func add(_ scheme: NetworkServer.Scheme, host: String = "") {
        var draft = NetworkServer()
        draft.scheme = scheme
        draft.host = host
        password = ""
        server = draft
    }

    private func add(_ kind: IPTVSource.Kind) {
        var draft = IPTVSource()
        draft.kind = kind
        password = ""
        playlist = draft
    }
}

/// A saved source: what it is, and changing or removing it. Holding its card on
/// Home opens the details; the menu on its own page opens any of the three.
struct SourceOptions: View {
    enum Subject: Identifiable, Equatable {
        case playlist(IPTVSource)
        case server(NetworkServer)

        var id: UUID {
            switch self {
            case .playlist(let source): return source.id
            case .server(let server): return server.id
            }
        }
    }

    enum Step { case details, edit, remove }

    let subject: Subject
    let start: Step

    @Environment(\.closePanel) private var close
    @ObservedObject private var iptv = IPTVStore.shared
    @State private var step: Step
    @State private var playlist: IPTVSource
    @State private var server: NetworkServer
    @State private var password: String

    init(subject: Subject, start: Step = .details) {
        self.subject = subject
        self.start = start
        _step = State(initialValue: start)
        switch subject {
        case .playlist(let source):
            _playlist = State(initialValue: source)
            _server = State(initialValue: NetworkServer())
            _password = State(initialValue: IPTVStore.shared.password(for: source))
        case .server(let server):
            _playlist = State(initialValue: IPTVSource())
            _server = State(initialValue: server)
            _password = State(initialValue: NetworkServerStore.shared.password(for: server))
        }
    }

    private var isPlaylist: Bool { if case .playlist = subject { return true } else { return false } }
    private var what: String { isPlaylist ? "playlist" : "server" }
    private var name: String {
        switch subject {
        case .playlist(let source): return source.displayName
        case .server(let server): return server.displayName
        }
    }

    private var title: String {
        switch step {
        case .details: return name
        case .edit: return "Edit \(what)"
        case .remove: return "Remove \(name)?"
        }
    }

    private var note: String? {
        guard step != .remove else { return nil }
        switch subject {
        case .playlist(let source): return source.kind.label + " playlist"
        case .server(let server): return server.scheme.label + " server"
        }
    }

    var body: some View {
        FloatingPanel(title: title, note: note, onBack: step == start ? nil : { step = start }) {
            switch step {
            case .details:
                details
                if case .playlist(let source) = subject {
                    PanelAction(text: "Refresh playlist", icon: "arrow.clockwise") {
                        close {
                            Shell.shared.open(.source)
                            Task { await IPTVStore.shared.load(source, force: true) }
                        }
                    }
                }
                PanelAction(text: "Edit \(what)", icon: "pencil") { step = .edit }
                PanelAction(text: "Remove \(what)", icon: "trash", danger: true) { step = .remove }
            case .edit:
                if isPlaylist {
                    PlaylistFields(source: $playlist, password: $password)
                } else {
                    ServerFields(server: $server, password: $password)
                }
                PanelButton(text: "Save", enabled: isPlaylist ? playlist.isComplete : server.isComplete, action: save)
                    .padding(.top, 4)
            case .remove:
                PanelNote(
                    text: isPlaylist
                        ? "The playlist and its sign-in go from this device. Nothing changes at your provider, and you can add it again."
                        : "The address and its sign-in go from this device. Nothing on the server is touched."
                )
                .padding(.bottom, 4)
                PanelAction(text: "Remove", icon: "trash", danger: true) { close(remove) }
            }
        }
    }

    private func save() {
        if isPlaylist {
            iptv.save(playlist, password: password)
            // Open right now: fetched again if it is another list from now on.
            if iptv.open?.id == playlist.id {
                Task { await iptv.load(playlist) }
            }
        } else {
            let changed = server
            NetworkServerStore.shared.save(changed, password: password)
            if NetworkBrowser.shared.server?.id == changed.id {
                NetworkBrowser.shared.open(changed, password: password)
            }
        }
        close(nil)
    }

    private func remove() {
        switch subject {
        case .playlist(let source):
            if iptv.open?.id == source.id { iptv.close() }
            iptv.remove(source)
        case .server(let server):
            if NetworkBrowser.shared.server?.id == server.id { NetworkBrowser.shared.close() }
            NetworkServerStore.shared.remove(server)
        }
    }

    // MARK: details

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(facts, id: \.0) { label, value in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(label)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .frame(width: 92, alignment: .leading)
                    Text(value)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .glass(GlassShape.card)
    }

    private var facts: [(String, String)] {
        var lines: [(String, String)] = []
        switch subject {
        case .server(let server):
            // The address already says who signs in.
            lines.append(("Address", server.subtitle))
        case .playlist(let source):
            lines.append(("Address", source.kind.usesXtream ? source.host : source.address))
            lines.append(("Username", source.kind.usesXtream ? source.username : ""))
            // The account and the date are known once it has been opened.
            if iptv.open?.id == source.id {
                if let account = iptv.account {
                    lines.append(("Status", account.status ?? ""))
                    lines.append(("Expires", account.expires.map {
                        $0.formatted(.dateTime.day().month(.wide).year())
                    } ?? "Not stated"))
                    lines.append(("Connections", account.maxConnections.map(String.init) ?? ""))
                }
                if let fetched = iptv.fetchedAt {
                    lines.append(("Updated", fetched.formatted(.relative(presentation: .named))))
                }
            }
        }
        return lines.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}
