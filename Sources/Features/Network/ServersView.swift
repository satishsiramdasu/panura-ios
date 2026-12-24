import SwiftUI

/// The source that is open: a playlist, or a folder on a file server.
///
/// Sources are listed on Home and opened from there, so one that closes goes
/// back to it.
struct ServersView: View {
    @ObservedObject private var iptv = IPTVStore.shared
    @ObservedObject private var browser = NetworkBrowser.shared

    private struct Request: Identifiable {
        let id = UUID()
        let subject: SourceOptions.Subject
        let step: SourceOptions.Step
    }

    @State private var request: Request?
    /// When what is open first had something in it to look at.
    @State private var listedSince: Date?

    var body: some View {
        InnerPage(title: title, options: options) {
            if iptv.open != nil {
                IPTVView()
            } else if !browser.levels.isEmpty {
                NetworkServerView()
            } else {
                Color.clear
            }
        }
        .floatingPanel(item: $request) { SourceOptions(subject: $0.subject, start: $0.step) }
        .onChange(of: iptv.open != nil || !browser.levels.isEmpty) { isOpen in
            if !isOpen {
                if Shell.shared.section == .ftp { Shell.shared.open(.home) }
                AdManager.shared.sectionClosed(since: listedSince)
            }
            listedSince = nil
        }
        // Walking into a folder empties the list for a moment: still one visit.
        .onChange(of: iptv.hasListing || !browser.entries.isEmpty) { listed in
            if listed, listedSince == nil { listedSince = Date() }
        }
    }

    private var title: String {
        iptv.open?.displayName ?? browser.levels.first?.name ?? "Your Videos"
    }

    private var options: [PageOption] {
        if let source = iptv.open {
            return [
                PageOption(title: "Refresh playlist", icon: "arrow.clockwise") { Task { await iptv.refresh() } },
                PageOption(title: "Edit playlist", icon: "pencil") { ask(.playlist(source), .edit) },
                PageOption(title: "Playlist details", icon: "info.circle") { ask(.playlist(source), .details) },
                PageOption(title: "Remove playlist", icon: "trash", danger: true) { ask(.playlist(source), .remove) },
            ]
        }
        guard let server = browser.server else { return [] }
        return [
            PageOption(title: "Edit server", icon: "pencil") { ask(.server(server), .edit) },
            PageOption(title: "Remove server", icon: "trash", danger: true) { ask(.server(server), .remove) },
        ]
    }

    private func ask(_ subject: SourceOptions.Subject, _ step: SourceOptions.Step) {
        request = Request(subject: subject, step: step)
    }
}
