import SwiftUI

/// Everything you sign into, in one place.
///
/// A NAS over SMB or SFTP, a playlist address, an Xtream or Dispatcharr
/// account — and, when they arrive, Jellyfin and the rest. They were two tabs,
/// and the split was never one a person could reason about: both are *an
/// address, a username, a password, and a list that comes back*. Which tab a
/// thing belonged to was a question only the app's own history could answer.
///
/// Three states, one screen, and the state is wherever you last were:
///
/// - Nothing open — the sources you have added, and the `+` that adds one.
/// - A playlist open — `IPTVView`, which draws channels, films and series.
/// - A folder open — `NetworkServerView`, which draws a directory listing.
///
/// Neither of those two draws its own list of sources any more, because it
/// never gets the chance: this screen only hands over once something is open,
/// and takes back over the moment it closes. That is also why the browse state
/// moved to `NetworkBrowser.shared` — the question "is a folder open?" is now
/// asked from above as well as inside.
struct ServersView: View {
    @ObservedObject private var iptv = IPTVStore.shared
    @ObservedObject private var browser = NetworkBrowser.shared
    @ObservedObject private var servers = NetworkServerStore.shared
    @Environment(\.screenChrome) private var chrome
    /// Set when shown as its own page over the app (like Downloads): adds Close.
    var onClose: (() -> Void)? = nil

    @State private var editingSource: IPTVSource?
    @State private var editingPassword = ""
    @State private var editingServer: NetworkServer?
    @State private var serverPassword = ""
    /// When what is open first had something in it to look at.
    @State private var listedSince: Date?

    var body: some View {
        VStack(spacing: 0) {
            if let onClose {
                InnerPageHeader(title: pageTitle) {
                    iptv.close()
                    browser.close()
                    onClose()
                }
            }
            Group {
                if iptv.open != nil {
                    IPTVView()
                } else if !browser.levels.isEmpty {
                    NetworkServerView()
                } else {
                    PanuraTheme.background
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(PanuraTheme.background)
        // Sources are opened from Home, so a source that closes itself goes back there.
        .onChange(of: iptv.open != nil || !browser.levels.isEmpty) { isOpen in
            if !isOpen {
                onClose?()
                AdManager.shared.sectionClosed(since: listedSince)
            }
            listedSince = nil
        }
        // Walking into a folder empties the list for a moment: still one visit.
        .onChange(of: iptv.hasListing || !browser.entries.isEmpty) { listed in
            if listed, listedSince == nil { listedSince = Date() }
        }
        .sheet(item: $editingSource) { source in
            IPTVSourceForm(
                source: source,
                password: $editingPassword,
                onSave: { edited in
                    iptv.save(edited, password: editingPassword)
                    editingSource = nil
                    Task { await iptv.load(edited, force: true) }
                },
                onCancel: { editingSource = nil }
            )
        }
        .sheet(item: $editingServer) { server in
            NetworkServerForm(
                server: server,
                password: $serverPassword,
                onSave: { edited in
                    servers.save(edited, password: serverPassword)
                    editingServer = nil
                },
                onCancel: { editingServer = nil }
            )
        }
    }

    private var pageTitle: String {
        if let source = iptv.open { return source.displayName }
        return browser.levels.first?.name ?? "Your Videos"
    }

}
