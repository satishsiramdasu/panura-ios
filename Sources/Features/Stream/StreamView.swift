import SwiftUI

/// Direct Links: an address you already have, a stream, a video file or a
/// playlist. It is typed at the bottom, on the keyboard, under the ones played
/// before; a playlist takes the page over with its channels.
struct StreamView: View {
    @StateObject private var model = StreamModel()
    @ObservedObject private var shell = Shell.shared
    @State private var urlText = ""
    @State private var referer = ""
    @State private var userAgent = ""
    @State private var showAdvanced = false
    @State private var playIndex = 0
    @State private var clearing = false
    /// Playlist search and group filter.
    @State private var query = ""
    @State private var group: String?

    private var typed: String { urlText.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        InnerPage(title: model.playlist == nil ? "Direct Links" : "Playlist", options: options) {
            if let playlist = model.playlist { channels(of: playlist) } else { links }
        }
        .onChange(of: urlText) { _ in model.error = nil }
        .confirmPanel(
            isPresented: $clearing, title: "Clear recent links?",
            text: "Only the list goes. No video is deleted.", action: "Clear"
        ) { model.clearHistory() }
    }

    private var options: [PageOption] {
        guard model.playlist == nil, !model.history.isEmpty else { return [] }
        return [PageOption(title: "Clear recent links", icon: "trash", danger: true) { clearing = true }]
    }

    // MARK: links

    private var links: some View {
        FloatingPage {
            if model.history.isEmpty {
                EmptyNote(
                    icon: "clock.arrow.circlepath", title: "No recent links",
                    text: "Paste a video or .m3u playlist link below. The ones you play are kept here."
                )
            } else {
                recent
            }
        } bar: {
            VStack(spacing: 6) {
                if let error = model.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(PanuraTheme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .floatingGlass(GlassShape.round(16))
                        .padding(.horizontal, 12)
                }
                if showAdvanced { advanced }
                linkBar
            }
        }
    }

    private var linkBar: some View {
        FloatingControls(home: shell.homeUnderSection, onBack: { shell.closeLinks() }) {
            FloatingField(
                text: $urlText, prompt: "Video or playlist link", icon: "link",
                keyboard: .URL, submit: .go, onSubmit: play
            ) {
                FieldGlyph(
                    icon: "slider.horizontal.3",
                    label: showAdvanced ? "Hide link options" : "Link options",
                    tint: showAdvanced ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant
                ) {
                    withAnimation(.easeOut(duration: 0.18)) { showAdvanced.toggle() }
                }
            }
            .disabled(model.isLoading)
        } end: {
            // Paste until there is a link, then play it.
            if model.isLoading {
                FloatingSeat { ProgressView().controlSize(.small) }
            } else if typed.isEmpty {
                FloatingSeat {
                    FloatingBarButton(icon: "doc.on.clipboard", label: "Paste") {
                        urlText = (UIPasteboard.general.string ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            } else {
                FloatingAccentSeat(icon: "play.fill", label: "Play", action: play)
            }
        }
    }

    /// The two things a gated site checks. Away until asked for: most links need
    /// neither.
    private var advanced: some View {
        VStack(spacing: 8) {
            PanelField(
                label: "Page the link came from", text: $referer,
                prompt: "https://site.com/watch/123", keyboard: .URL
            )
            PanelField(label: "User-Agent", text: $userAgent, prompt: "Mozilla/5.0 …")
        }
        .padding(12)
        .floatingGlass(GlassShape.round(20))
        .padding(.horizontal, 12)
    }

    private var recent: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.history, id: \.self) { entry in
                    HStack(spacing: 0) {
                        Button {
                            urlText = entry
                            play()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "link")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(PanuraTheme.accent)
                                    .frame(width: 36, height: 36)
                                    .background(Color.white.opacity(0.10), in: GlassShape.round(10))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Self.host(of: entry))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(PanuraTheme.onSurface)
                                    Text(entry)
                                        .font(.caption2)
                                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                                }
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.leading, 12)
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isLoading)
                        FieldGlyph(icon: "xmark", label: "Remove") { model.remove(entry) }
                            .padding(.trailing, 6)
                    }
                    .glassCard()
                }
                FloatingListEnd()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private static func host(of address: String) -> String {
        guard let host = URL(string: address)?.host else { return address }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: playlist

    private var filteredChannels: [M3UChannel] {
        guard let playlist = model.playlist else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces)
        return playlist.channels.filter { channel in
            (group == nil || channel.group == group)
                && (q.isEmpty || channel.name.localizedCaseInsensitiveContains(q))
        }
    }

    private func channels(of playlist: M3UPlaylist) -> some View {
        let shown = filteredChannels
        let groups = playlist.groups
        return FloatingPage {
            VStack(spacing: 4) {
                if !groups.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            GlassChip(label: "All", selected: group == nil) { group = nil }
                            ForEach(groups, id: \.self) { name in
                                GlassChip(label: name, selected: group == name) {
                                    group = group == name ? nil : name
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                if shown.isEmpty {
                    EmptyNote(
                        icon: "magnifyingglass", title: "No channels found",
                        text: query.isEmpty
                            ? "No channels in this category." : "Try a different search or category."
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { index, channel in
                                channelRow(channel) { playChannel(channel, at: index) }
                            }
                            FloatingListEnd()
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }
                    .scrollDismissesKeyboard(.immediately)
                }
            }
        } bar: {
            FloatingControls(onBack: closePlaylist) {
                FloatingField(text: $query, prompt: "Search \(playlist.channels.count) channels")
            }
        }
    }

    private func channelRow(_ channel: M3UChannel, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if let logo = channel.logo {
                        RemoteImage(url: logo) { $0.resizable().scaledToFit() } placeholder: {
                            Image(systemName: "tv").foregroundStyle(PanuraTheme.onSurfaceVariant)
                        }
                    } else {
                        Image(systemName: "tv").foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                    if let group = channel.group, !group.isEmpty {
                        Text(group).font(.caption2).foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassCard()
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
    }

    private func closePlaylist() {
        model.clearPlaylist()
        query = ""
        group = nil
    }

    // MARK: playback

    private var headers: [String: String] {
        var headers: [String: String] = [:]
        let page = self.referer.trimmingCharacters(in: .whitespaces)
        let ua = userAgent.trimmingCharacters(in: .whitespaces)
        if !page.isEmpty { headers["Referer"] = page }
        if !ua.isEmpty { headers["User-Agent"] = ua }
        return headers
    }

    /// What the field will accept, and what it makes of it.
    ///
    /// `URL(string:)` says yes to almost anything — "hello" parses, with no
    /// scheme and no host — which is how a typed word reached the player,
    /// failed, closed itself and left a card on Home promising to resume it.
    /// An address needs a scheme this app can fetch and something to fetch it
    /// from; a bare `example.com/x.m3u8` is the one shorthand worth accepting,
    /// because it is what a paste out of a chat window looks like.
    private static let playableSchemes: Set<String> = [
        "http", "https", "rtsp", "rtmp", "rtmps", "mms", "udp", "rtp",
        "smb", "ftp", "ftps", "sftp", "nfs", "file"
    ]

    private static func address(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }

        let candidate: String
        if trimmed.contains("://") {
            candidate = trimmed
        } else if trimmed.contains("."), !trimmed.hasPrefix(".") {
            candidate = "https://" + trimmed
        } else {
            return nil
        }

        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              playableSchemes.contains(scheme),
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    private func play() {
        let trimmed = urlText.trimmingCharacters(in: .whitespaces)
        guard !model.isLoading else { return }
        guard let raw = Self.address(from: trimmed) else {
            model.error = "That is not an address. A link usually starts with http:// and ends in .m3u8, .mp4 or .m3u."
            return
        }
        // Pasted links and .m3u entries commonly carry the gate as
        // `…/master.m3u8#referer=https%3A%2F%2Fsite.com`.
        let (url, fragmentReferer) = RefererFragment.split(raw)
        var headers = self.headers
        if let fragmentReferer { headers["Referer"] = fragmentReferer }

        model.error = nil
        Task {
            model.isLoading = true
            // Asked before the player is opened rather than after it has
            // failed. A player that appears and dies says less than a line of
            // text under the field, and it is the thing that was leaving a
            // resume card behind.
            let reachable = await StreamProbe.reachable(url: url, headers: headers)
            guard reachable else {
                model.isLoading = false
                model.error = "Could not open that link. Check the address, or add the page it came from in the link options."
                return
            }

            // A .m3u is usually a channel list, and playing it as one stream
            // hands the user whichever channel happens to be first. Only the
            // body can tell a list from a stream, so it is read before playing.
            let isPlaylistCandidate = url.pathExtension.lowercased() == "m3u"
                || url.absoluteString.lowercased().contains(".m3u?")
                || url.pathExtension.lowercased() == "m3u8"
            if isPlaylistCandidate, await model.loadPlaylistIfAny(url, headers: headers) {
                model.isLoading = false
                model.remember(trimmed)
                return
            }
            model.isLoading = false
            model.remember(trimmed)
            PlaybackSession.shared.play(
                MediaItem(title: url.lastPathComponent, url: url, headers: headers),
                playlist: channelPlaylist()
            )
        }
    }

    /// A channel out of a loaded list.
    ///
    /// The list stays open behind the player, and goes to it too: next and
    /// previous walk the channels in the order they were being read.
    private func playChannel(_ channel: M3UChannel, at index: Int) {
        playIndex = index
        // An episode goes on to the next of its show; anything else, to the
        // next in the list.
        let show = Shows.queue(channel: channel, in: model.playlist?.channels ?? [], source: "link")
        ShowQueues.shared.offer(show)
        PlaybackSession.shared.play(
            MediaItem(title: channel.name, url: channel.url, headers: headers),
            playlist: show == nil ? channelPlaylist() : nil
        )
    }

    /// Next/previous walks the channel list as filtered on screen, so the order
    /// in the player is the order that was being looked at.
    private func channelPlaylist() -> PlayerPlaylist? {
        let channels = filteredChannels
        guard channels.count > 1 else { return nil }
        let headers = self.headers
        return PlayerPlaylist(count: channels.count, startIndex: playIndex) { i in
            guard i >= 0, i < channels.count else { return nil }
            return MediaItem(title: channels[i].name, url: channels[i].url, headers: headers)
        } row: { i in
            guard i >= 0, i < channels.count else { return PlayerPlaylist.Row(title: "") }
            return PlayerPlaylist.Row(title: channels[i].name, imageURL: channels[i].logo)
        }
    }
}
