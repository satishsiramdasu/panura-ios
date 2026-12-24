import SwiftUI

/// Where the app opens: what you were watching, what you put aside, and the
/// places a video can come from. The address bar floats at the bottom, with the
/// page you were on above it.
///
/// Somebody new gets a film to try, the newest videos on the device and the way
/// to a TV instead of an empty screen (`HomeStart`); all three go as the lists
/// fill up.
struct HomeView: View {
    static let sectionGap: CGFloat = 22

    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var session = BrowserSession.shared
    @ObservedObject private var chrome = BrowserChrome.shared
    @ObservedObject private var iptv = IPTVStore.shared
    @ObservedObject private var servers = NetworkServerStore.shared
    @ObservedObject private var cast = CastManager.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.destinationIsActive) private var isActive

    @AppStorage("home_film_closed") private var filmClosed = false
    /// The last page is offered until it is put away, and one closed from its
    /// card must not come straight back as "continue". Forgotten once the
    /// browser opens something again.
    @AppStorage("home_hidden_page") private var hiddenPage = ""

    @State private var addingSource = false
    @State private var options: SourceOptions.Subject?
    @State private var searching = false
    @State private var checkingResume: String?
    @State private var openingLater: String?
    @State private var removing: ResumeEntry?
    @State private var clearing = false
    @State private var toast: String?

    private var start: HomeStart {
        HomeStart(
            newcomer: Newcomer.isNew,
            filmClosed: filmClosed,
            toResume: store.continueWatching.count,
            finishedAny: !store.watchedLog.isEmpty,
            everCast: Newcomer.everCast || cast.lastDevice != nil
        )
    }

    private var openPage: URL? { session.hasPage ? session.lastURL : nil }
    private var lastPage: SiteEntry? {
        store.lastVisited.flatMap { $0.url == hiddenPage ? nil : $0 }
    }
    private var cardShown: Bool { openPage != nil || lastPage != nil }
    private var cardSpace: CGFloat { cardShown ? BarMetrics.pageCardSpace : 0 }

    var body: some View {
        let start = start
        VStack(spacing: 0) {
            AppHeader(title: "Panura") { AppMenu(onHome: true) }
            FloatingPage(extra: cardSpace) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if start.film {
                            FilmCard(onTry: { Shell.shared.browse(HomeStart.filmPage) }) {
                                withAnimation(.easeOut(duration: 0.2)) { filmClosed = true }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, Self.sectionGap)
                        }
                        if !store.continueWatching.isEmpty { continueWatching }
                        if !store.watchLater.isEmpty { watchLater }
                        if start.phone {
                            NewestOnPhone(
                                resuming: Set(store.continueWatching.filter(\.isLocal).map(\.title)),
                                isActive: isActive
                            ) { toast = $0 }
                        }
                        yourVideos
                        if start.tv { tvRow }
                        FloatingListEnd(extra: cardSpace)
                    }
                    .padding(.top, 8)
                }
            } over: {
                pageCard
            } bar: {
                AddressBar(inBrowser: false)
            }
        }
        .toast($toast, foot: BarMetrics.space + cardSpace + 24)
        .pageBackdrop()
        .task { await store.pruneDeadResumes() }
        .onChange(of: openPage) { if $0 != nil { hiddenPage = "" } }
        .onChange(of: chrome.homeAddressRequest) { _ in
            withoutSheetAnimation { searching = true }
        }
        .fullScreenCover(isPresented: $searching) {
            AddressScreen(
                onNavigate: { text in
                    withoutSheetAnimation { searching = false }
                    Shell.shared.browse(text)
                },
                onDismiss: { withoutSheetAnimation { searching = false } }
            )
        }
        .floatingPanel(isPresented: $addingSource) { AddSourcePanel() }
        .floatingPanel(item: $options) { SourceOptions(subject: $0) }
        .floatingPanel(item: $removing) { entry in
            FloatingAlert(title: "Remove from Continue Watching", text: "Remove \"\(entry.title)\"?") {
                AlertButton("Cancel")
                AlertButton("Remove", icon: "trash", danger: true) { store.removeCard(entry) }
            }
        }
        .confirmPanel(
            isPresented: $clearing, title: "Clear Continue Watching",
            text: "Remove all \(store.continueWatching.count) items? The videos stay, saved ones too; only the resume points go.",
            action: "Clear all"
        ) { store.clearWatching() }
        .welcomeNotice()
    }

    // MARK: - carry on browsing

    /// The page the browser is holding, or was last on. The last one is offered
    /// rather than reopened: nothing is fetched until it is pressed.
    @ViewBuilder
    private var pageCard: some View {
        if let url = openPage {
            let title = chrome.title.isEmpty ? url.absoluteString : chrome.title
            FloatingPageCard(
                title: title,
                note: "Open now · " + Self.host(url.absoluteString),
                open: true,
                entry: SiteEntry(url: url.absoluteString, title: title),
                onOpen: { Shell.shared.open(.browser) },
                onClose: {
                    hiddenPage = store.lastVisited?.url ?? ""
                    chrome.closePage()
                }
            )
        } else if let last = lastPage {
            FloatingPageCard(
                title: last.title.isEmpty ? last.url : last.title,
                note: "Continue where you left off · " + Self.host(last.url),
                open: false,
                entry: last,
                onOpen: { Shell.shared.browse(last.url) },
                onClose: { hiddenPage = last.url }
            )
        }
    }

    private static func host(_ address: String) -> String {
        let host = URL(string: address)?.host ?? address
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: - watching

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: "Continue Watching", action: "Clear all", icon: "trash") { clearing = true }
            HomeRow {
                ForEach(store.continueWatching) { entry in
                    HomePosterCard(
                        key: entry.url,
                        title: entry.title,
                        picture: entry.picture,
                        fallback: entry.isLocal ? "film" : "link",
                        chip: entry.isUpNext ? "Next episode" : entry.timeLeftLabel,
                        progress: entry.progress,
                        busy: checkingResume == entry.url,
                        expired: entry.isExpired
                    )
                    .overlay { if entry.isExpired { expiredMenu(entry) } }
                    .onTapGesture { if !entry.isExpired { resume(entry) } }
                    .contextMenu {
                        Button(role: .destructive) { removing = entry } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.bottom, Self.sectionGap)
    }

    /// For a card whose link has gone: a tap offers the page it came from.
    private func expiredMenu(_ entry: ResumeEntry) -> some View {
        Menu {
            Section("This link has expired. The page it came from may still work.") {
                if let page = entry.sourcePage {
                    Button { Shell.shared.browse(page.absoluteString) } label: {
                        Label("Visit website", systemImage: "safari")
                    }
                }
                Button(role: .destructive) { store.removeCard(entry) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(entry.title + ", link expired")
    }

    private func resume(_ entry: ResumeEntry) {
        guard checkingResume == nil else { return }
        checkingResume = entry.url
        Task {
            let item = await BrowsingStore.playable(entry.mediaItem, seconds: entry.duration)
            checkingResume = nil
            if let item {
                PlaybackSession.shared.play(item)
            } else if LocalVideosModel.isLibrary(entry.mediaItem) {
                // Kept as it is: iCloud may only be out of reach.
                toast = "Couldn't open that video. It may be deleted, or still in iCloud."
            } else {
                store.markExpired(url: entry.url)
                toast = "That link has expired."
            }
        }
    }

    private var watchLater: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: "Watch Later", action: "Show all") { Shell.shared.open(.library(.later)) }
            HomeRow {
                ForEach(store.watchLater.prefix(20)) { entry in
                    HomePosterCard(
                        key: entry.url,
                        title: entry.title,
                        picture: entry.isLocal == true
                            ? .library(entry.url) : .web(entry.poster, entry.posterAlt),
                        fallback: entry.isLocal == true || entry.stream != nil ? "film" : "globe",
                        busy: openingLater == entry.url
                    )
                    .onTapGesture { openLater(entry) }
                    .contextMenu {
                        Button(role: .destructive) { store.removeWatchLater(url: entry.url) } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.bottom, Self.sectionGap)
    }

    private func openLater(_ entry: SiteEntry) {
        if let film = entry.stream {
            PlaybackSession.shared.play(film)
            return
        }
        guard entry.isLocal == true else {
            // The page, so its stream is found again.
            Shell.shared.browse(entry.url)
            return
        }
        guard openingLater == nil else { return }
        openingLater = entry.url
        Task {
            defer { openingLater = nil }
            guard let url = await LocalVideosModel.resolveURL(localIdentifier: entry.url) else {
                toast = "Couldn't open that video. It may still be in iCloud."
                return
            }
            PlaybackSession.shared.play(.library(entry.url, title: entry.title, url: url))
        }
    }

    // MARK: - your videos

    private static let isPad = UIDevice.current.userInterfaceIdiom == .pad

    /// One card per place a video can come from. The badge says what kind it is.
    private var yourVideos: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 10), count: sizeClass == .regular ? 5 : 3
        )
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Your Videos")
            LazyVGrid(columns: columns, spacing: 10) {
                card(Self.isPad ? "ipad" : "iphone", "Internal Storage", Self.isPad ? "This iPad" : "This iPhone") {
                    Shell.shared.open(.videos)
                }
                card("link", "Direct Links", "URL") { Shell.shared.open(.links) }
                ForEach(iptv.sources) { source in
                    held(card("play.tv", source.displayName, source.kind.label) { Self.open(source) }, .playlist(source))
                }
                ForEach(servers.servers) { server in
                    held(card("folder", server.displayName, server.scheme.label) { Self.open(server) }, .server(server))
                }
                addCard
            }
            .padding(.horizontal, 16)
            if !iptv.sources.isEmpty || !servers.servers.isEmpty {
                Text("Hold a source to edit or remove it.")
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant.opacity(0.7))
                    .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, Self.sectionGap)
    }

    static func open(_ source: IPTVSource) {
        Shell.shared.open(.source)
        Task { await IPTVStore.shared.load(source) }
    }

    static func open(_ server: NetworkServer) {
        NetworkBrowser.shared.open(server, password: NetworkServerStore.shared.password(for: server))
        Shell.shared.open(.source)
    }

    /// Holding a source's card opens what can be done with it.
    private func held<Card: View>(_ card: Card, _ subject: SourceOptions.Subject) -> some View {
        card.onLongPressGesture(minimumDuration: 0.45) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            options = subject
        }
        .accessibilityAction(named: "Options") { options = subject }
    }

    private func card(
        _ icon: String, _ title: String, _ badge: String, action: @escaping () -> Void
    ) -> some View {
        // A tap gesture, not a button: a button would fire as a hold ends.
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(PanuraTheme.accent)
                .frame(height: 28)
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(badge.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 108)
        .glass(GlassShape.round(16))
        .contentShape(GlassShape.round(16))
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var addCard: some View {
        Button { addingSource = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 24, weight: .medium)).frame(height: 28)
                Text("Add source").font(.caption.weight(.medium)).lineLimit(1)
                Text("Playlist, NAS").font(.system(size: 10)).lineLimit(1)
            }
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .frame(height: 108)
            .overlay(
                GlassShape.round(16).strokeBorder(
                    PanuraTheme.onSurfaceVariant.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
            )
            .contentShape(GlassShape.round(16))
        }
        .buttonStyle(.plain)
    }

    // MARK: - the way to a TV

    private var tvRow: some View {
        // Only what a search somebody asked for has found: Home never looks by itself.
        let found = cast.devices.first?.name
        return StartRow(
            icon: "tv",
            title: found ?? "Watch on your TV",
            note: found == nil ? "TV app, Chromecast or any web browser" : "Found on your Wi-Fi",
            action: found == nil ? nil : "Connect"
        ) { CastPicker.shared.open() }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
    }
}
