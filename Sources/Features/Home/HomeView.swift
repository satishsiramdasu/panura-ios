import SwiftUI

/// Home tab. Mirrors Android's `HomeTab`: search header, then Continue browsing,
/// Shortcuts, Continue Watching, Explore, and the two play-something cards.
struct HomeView: View {
    /// Hands a raw address-bar string (URL or search terms) to the Browser tab.
    var onOpenBrowser: (String) -> Void
    /// Home is the hub for everything without a seat in the bottom bar, so the
    /// Options grid needs a way to send you there.
    var onOpenSection: (AppDestination) -> Void = { _ in }
    var onSettings: () -> Void = {}
    var onAbout: () -> Void = {}
    var onHelp: () -> Void = {}
    var onReport: () -> Void = {}

    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var session = BrowserSession.shared
    @ObservedObject private var browserChrome = BrowserChrome.shared
    @ObservedObject private var iptv = IPTVStore.shared
    @ObservedObject private var servers = NetworkServerStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var showAddSource = false
    @State private var editingSource: IPTVSource?
    @State private var editingServer: NetworkServer?
    @State private var editingPassword = ""
    @State private var removingSource: IPTVSource?
    @State private var removingServer: NetworkServer?

    @State private var showAddress = false
    @State private var showBookmarksSheet = false
    @State private var editingBookmark: SiteEntry?

    /// The Library, and which tab it opens on — one value, not two.
    ///
    /// It was a flag plus a separate tab, and the sheet's content read the tab
    /// as it stood when the sheet was built, which could be the previous one:
    /// Later opened on Continue until a tab was touched. Presenting *by* the
    /// tab hands the sheet the value it was opened with.
    @State private var library: LibrarySheet.Tab?
    /// URL of the resume card being checked, so it can show it is working.
    @State private var checkingResume: String?
    /// The card a Remove was asked for — held until it is confirmed.
    @State private var pendingRemove: ResumeEntry?

    /// Said once, when a card turns out to be dead.
    @State private var resumeToast: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if session.hasPage, let url = session.lastURL {
                        openNowCard(url)
                    } else if let last = store.lastVisited {
                        continueBrowsingCard(last)
                    }
                    bookmarksSection
                    if !store.continueWatching.isEmpty { continueWatchingSection }
                    yourVideosSection
                    moreSection
                }
                .padding(.vertical, 20)
            }
            .background(PanuraTheme.background)
            .navigationBarHidden(true)
            .overlay(alignment: .bottom) {
                if let resumeToast {
                    Text(resumeToast)
                        .font(.footnote)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(PanuraTheme.surfaceContainerHigh, in: Capsule())
                        .padding(.bottom, 16)
                }
            }
        }
        // Sweeps the saved links each time Home comes up. A card is a promise
        // that tapping it plays something, and browser stream URLs expire in
        // hours — Android does the same sweep from its Home for the same reason.
        .task { await store.pruneDeadResumes() }
        .onChange(of: browserChrome.homeAddressRequest) { _ in
            withoutSheetAnimation { showAddress = true }
        }
        .sheet(isPresented: $showAddSource) {
            AddSourceSheet { showAddSource = false }
        }
        .sheet(item: $editingSource) { source in
            IPTVSourceForm(
                source: source,
                password: $editingPassword,
                onSave: { edited in
                    iptv.save(edited, password: editingPassword)
                    editingSource = nil
                },
                onCancel: { editingSource = nil }
            )
        }
        .sheet(item: $editingServer) { server in
            NetworkServerForm(
                server: server,
                password: $editingPassword,
                onSave: { edited in
                    servers.save(edited, password: editingPassword)
                    editingServer = nil
                },
                onCancel: { editingServer = nil }
            )
        }
        .alert(
            "Remove this source?",
            isPresented: Binding(
                get: { removingSource != nil || removingServer != nil },
                set: { if !$0 { removingSource = nil; removingServer = nil } }
            )
        ) {
            Button("Remove", role: .destructive) {
                if let source = removingSource { iptv.remove(source) }
                if let server = removingServer { servers.remove(server) }
                removingSource = nil
                removingServer = nil
            }
            Button("Cancel", role: .cancel) {
                removingSource = nil
                removingServer = nil
            }
        } message: {
            Text("It comes off Home, and the sign-in is deleted from this device.")
        }
        .fullScreenCover(isPresented: $showAddress) {
            AddressScreen(
                onNavigate: { text in
                    withoutSheetAnimation { showAddress = false }
                    onOpenBrowser(text)
                },
                onDismiss: { withoutSheetAnimation { showAddress = false } }
            )
        }
        .sheet(isPresented: $showBookmarksSheet) { bookmarksSheet }
        // A row in there hands its video to the session and closes rather
        // than presenting a player underneath this sheet; this is where it
        // starts. See `PlaybackSession.playWhenDismissed`.
        .sheet(
            item: $library,
            onDismiss: { PlaybackSession.shared.flushPending() }
        ) { tab in
            LibrarySheet(tab: tab, onOpenBrowser: onOpenBrowser)
        }
        .sheet(item: $editingBookmark) { BookmarkEditor(entry: $0) }
        .confirmationDialog(
            "Remove from Continue Watching?",
            isPresented: Binding(
                get: { pendingRemove != nil },
                set: { if !$0 { pendingRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let entry = pendingRemove { store.removeCard(entry) }
                pendingRemove = nil
            }
            Button("Cancel", role: .cancel) { pendingRemove = nil }
        } message: {
            Text(pendingRemove.map { "\"\($0.title)\" will stop showing here." } ?? "")
        }
    }

    private func openLibrary(_ tab: LibrarySheet.Tab) {
        library = tab
    }

    // MARK: the page that is open

    /// The site the browser is on, with the way to close it.
    private func openNowCard(_ url: URL) -> some View {
        let title = browserChrome.title.isEmpty ? (url.host ?? url.absoluteString) : browserChrome.title
        return HStack(spacing: 12) {
            Button {
                onOpenSection(.web)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.system(size: 20))
                        .foregroundStyle(PanuraTheme.accent)
                        .frame(width: 42, height: 42)
                        .background(PanuraTheme.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("Open now · " + (url.host ?? ""))
                            .font(.caption2)
                            .foregroundStyle(PanuraTheme.accent)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                browserChrome.closePage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurface)
                    .frame(width: 40, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the page")
        }
        .padding(12)
        .background(PanuraTheme.surfaceVariant, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 16)
    }

    // MARK: your videos

    /// One card per place a video can come from. The badge says what kind it is.
    private var yourVideosSection: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: sizeClass == .regular ? 5 : 3
        )
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Your Videos")
            LazyVGrid(columns: columns, spacing: 10) {
                sourceCard(
                    icon: UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone",
                    title: "Internal Storage",
                    badge: UIDevice.current.userInterfaceIdiom == .pad ? "This Tablet" : "This Phone"
                ) { onOpenSection(.videos) }

                sourceCard(icon: "link", title: "Direct Links", badge: "URL") {
                    onOpenSection(.stream)
                }

                ForEach(iptv.sources) { source in
                    sourceCard(
                        icon: "play.tv.fill", title: source.displayName, badge: source.kind.label
                    ) { open(source) }
                    .contextMenu {
                        Button {
                            editingPassword = iptv.password(for: source)
                            editingSource = source
                        } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { removingSource = source } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }

                ForEach(servers.servers) { server in
                    sourceCard(
                        icon: "externaldrive.fill", title: server.displayName, badge: server.scheme.label
                    ) {
                        NetworkBrowser.shared.open(server, password: servers.password(for: server))
                        onOpenSection(.ftp)
                    }
                    .contextMenu {
                        Button {
                            editingPassword = servers.password(for: server)
                            editingServer = server
                        } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { removingServer = server } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }

                addSourceCard
            }
            .padding(.horizontal, 16)
            if !iptv.sources.isEmpty || !servers.servers.isEmpty {
                Text("Hold a source to edit or remove it.")
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant.opacity(0.7))
                    .padding(.horizontal, 16)
            }
        }
    }

    private func open(_ source: IPTVSource) {
        onOpenSection(.ftp)
        Task {
            await iptv.load(source)
            // After the listing, never in front of it, and only when it
            // loaded (docs/ads.md §5).
            if iptv.failure == nil, iptv.hasListing {
                AdManager.shared.showInterstitial(.servers)
            }
        }
    }

    private func sourceCard(
        icon: String, title: String, badge: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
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
            .background(PanuraTheme.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    /// A dashed outline where the next card would go.
    private var addSourceCard: some View {
        Button { showAddSource = true } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .medium))
                    .frame(height: 28)
                Text("Add source")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .frame(height: 108)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(
                        PanuraTheme.onSurfaceVariant.opacity(0.45),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    // MARK: more

    /// Everything that is not a place, two to a row.
    private var moreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("More")
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2),
                spacing: 8
            ) {
                moreRow("Watch history", "clock.arrow.circlepath") { openLibrary(.history) }
                moreRow("Watch later", "clock.fill") { openLibrary(.later) }
                moreRow("Settings", "gearshape.fill", action: onSettings)
                moreRow("Help", "questionmark.circle", action: onHelp)
                moreRow("Report a problem", "exclamationmark.bubble", action: onReport)
                if VersionStore.storeLinkReady {
                    moreRow("Rate Panura", "star.fill") {
                        UIApplication.shared.open(VersionStore.storeURL)
                    }
                }
                ShareLink(
                    item: VersionStore.storeLinkReady ? VersionStore.storeURL : URL(string: "https://panura.app")!,
                    message: Text("Panura — browse, play & cast web videos.")
                ) {
                    moreRowLabel("Share Panura", "square.and.arrow.up")
                }
                .buttonStyle(.plain)
                moreRow("About", "info.circle", action: onAbout)
            }
            .padding(.horizontal, 16)
        }
    }

    private func moreRow(
        _ title: String, _ icon: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { moreRowLabel(title, icon) }
            .buttonStyle(.plain)
    }

    private func moreRowLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(width: 22)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(PanuraTheme.surfaceContainer, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: bookmarks

    private var bookmarksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Shortcuts", showAll: !store.bookmarks.isEmpty) {
                showBookmarksSheet = true
            }
            if store.bookmarks.isEmpty {
                emptyHint("Add any website as a bookmark to show here.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.bookmarks.prefix(10)) { item in
                            BookmarkTile(entry: item)
                                .onTapGesture { onOpenBrowser(item.url) }
                                .contextMenu {
                                    Button { editingBookmark = item } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        store.removeBookmark(url: item.url)
                                    } label: { Label("Delete", systemImage: "trash") }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    // MARK: carry on browsing

    /// The page the browser was last on, offered rather than reopened.
    ///
    /// The app does not restore the browser tab and does not reload the site —
    /// an app that silently fetches a page on launch spends somebody's data on
    /// a guess, and lands them on a video site they were finished with. This is
    /// the same fact as a tap instead: one line, the page's own name, the host
    /// underneath, and nothing happens until it is pressed.
    ///
    /// It is absent after private browsing and after Clear History, because it
    /// reads from history and both of those leave none.
    private func continueBrowsingCard(_ entry: SiteEntry) -> some View {
        Button { onOpenBrowser(entry.url) } label: {
            HStack(spacing: 12) {
                // The site's own mark, which is how people recognise a site
                // — the card says a name and a host, and neither is read as
                // fast as the icon. The back-arrow glyph stays as the fallback
                // for a site with no icon, or no network to fetch one.
                // The page's own poster when it gave one — the 120x68 size
                // used app-wide — and the site's mark otherwise.
                if let poster = entry.poster.flatMap(URL.init(string:)) {
                    PosterThumb(
                        url: poster, alternate: entry.posterAlt.flatMap(URL.init(string:)),
                        fallback: "globe", width: 120, height: 68, corner: 8
                    )
                } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(PanuraTheme.accentSoft)
                    .frame(width: 42, height: 42)
                    .overlay {
                        RemoteImage(url: entry.faviconURL) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFit()
                                    .frame(width: 22, height: 22)
                                    .clipShape(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    )
                            } else {
                                Image(systemName: "arrow.uturn.left.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(PanuraTheme.accent)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Continue where you left off")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(1)
                    // The page's own name first and its host under it. A title
                    // is what somebody remembers reading; a host is how they
                    // check it is the right one.
                    Text(entry.title.isEmpty ? entry.url : entry.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let host = URL(string: entry.url)?.host {
                        Text(host)
                            .font(.caption2)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .padding(12)
            .background(PanuraTheme.surfaceVariant, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityLabel("Continue browsing \(entry.title.isEmpty ? entry.url : entry.title)")
    }

    // MARK: continue watching

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // "Show all", the same affordance Bookmarks uses, because it is
            // the same act: this row is the first few of a list, and that is
            // the rest of it. It said "Manage" with a slider glyph while the
            // sheet it opened was a resume manager and nothing else — the
            // sheet is the Library now, and two words for one gesture on one
            // screen is how a person learns that two things are different
            // when they are not.
            //
            // Removing still lives in there, which is what "Manage" was for.
            // It was never the reason anybody pressed it.
            sectionHeader("Continue Watching", showAll: true) {
                openLibrary(.watching)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(store.continueWatching) { entry in
                        ContinueWatchingCard(entry: entry)
                            // Checked before it opens, not after: a saved stream
                            // URL is a token with an expiry, and the failure it
                            // produces inside the player is a black screen with
                            // no explanation.
                            .overlay {
                                if checkingResume == entry.url {
                                    ZStack {
                                        Color.black.opacity(0.45)
                                        ProgressView().controlSize(.small)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                            // A dead card asks instead of opening. Tapping it
                            // used to start a check that ended in the card
                            // vanishing; now the card says what it is and
                            // offers the two things worth doing with it.
                            .overlay {
                                if entry.isExpired { expiredMenu(entry) }
                            }
                            .onTapGesture { if !entry.isExpired { openResume(entry) } }
                            .contextMenu {
                                Button(role: .destructive) {
                                    pendingRemove = entry
                                } label: { Label("Remove", systemImage: "trash") }
                            }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// The whole card, as a menu, for an entry whose link has died.
    ///
    /// An overlay rather than a second card: the card underneath already draws
    /// itself faded, and this only has to catch the tap and offer the choice.
    private func expiredMenu(_ entry: ResumeEntry) -> some View {
        Menu {
            Section("This link has expired. The page it came from may still work.") {
                if let page = entry.sourcePage {
                    Button {
                        onOpenBrowser(page.absoluteString)
                    } label: { Label("Visit website", systemImage: "safari") }
                }
                Button(role: .destructive) {
                    store.removeCard(entry)
                } label: { Label("Delete", systemImage: "trash") }
            }
        } label: {
            Color.clear.contentShape(Rectangle())
        }
        .menuOrder(.fixed)
    }

    /// Verifies before playing, and drops the entry if the link is gone. The
    /// toast matters: a card vanishing under your finger with no word is a bug,
    /// the same thing with a line of text is an explanation.
    private func openResume(_ entry: ResumeEntry) {
        guard checkingResume == nil else { return }
        checkingResume = entry.url
        Task {
            let alive = await BrowsingStore.isAlive(entry)
            checkingResume = nil
            if alive {
                PlaybackSession.shared.play(entry.mediaItem)
            } else {
                // Marked, not deleted. The card stays, greyed, offering the
                // page it came from - which is nearly always still there.
                store.markExpired(url: entry.url)
                flashResume("That link has expired.")
            }
        }
    }

    /// The one toast this screen has. Cleared only if nothing else has claimed
    /// it since, so a second message is not wiped by the first one's timer.
    private func flashResume(_ message: String) {
        resumeToast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if resumeToast == message { resumeToast = nil }
        }
    }

    // MARK: sheets

    private var bookmarksSheet: some View {
        NavigationStack {
            List {
                ForEach(store.bookmarks) { item in
                    Button {
                        showBookmarksSheet = false
                        onOpenBrowser(item.url)
                    } label: { SiteRow(entry: item) }
                        .buttonStyle(.plain)
                }
                .onDelete { store.removeBookmark(url: store.bookmarks[$0.first ?? 0].url) }
                .onMove { store.moveBookmarks(from: $0, to: $1) }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { EditButton() }
                ToolbarItem(placement: .navigationBarTrailing) {
                    SheetCloseButton { showBookmarksSheet = false }
                }
            }
        }
    }

    // MARK: bits

    /// Title, an optional "Show all", and an optional trailing action —
    /// Android's `SectionHeader`, which carries the same two slots.
    private func sectionHeader(
        _ title: String,
        showAll: Bool = false,
        actionLabel: String? = nil,
        actionIcon: String? = nil,
        action: @escaping () -> Void = {}
    ) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            if showAll {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text("Show all").font(.caption)
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .foregroundStyle(PanuraTheme.accent)
                }
                .buttonStyle(.plain)
            }
            if let actionLabel {
                Button(action: action) {
                    HStack(spacing: 3) {
                        if let actionIcon {
                            Image(systemName: actionIcon).font(.system(size: 11))
                        }
                        Text(actionLabel).font(.caption)
                    }
                    .foregroundStyle(PanuraTheme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
    }
}

// MARK: - tiles

private struct BookmarkTile: View {
    let entry: SiteEntry

    var body: some View {
        VStack(spacing: 4) {
            Favicon(entry: entry, size: 30)
                .padding(13)
                .background(PanuraTheme.surfaceVariant, in: Circle())
            Text(entry.title)
                .font(.caption2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(width: 72)
        .contentShape(Rectangle())
    }
}

private struct ContinueWatchingCard: View {
    let entry: ResumeEntry

    /// The grabbed frame, decoded once when the card appears and off the main
    /// thread. A computed property would re-read the file on every layout pass,
    /// and the row is a horizontal scroller. The file lives in Caches and may
    /// be gone, so a failed load is ordinary.
    @State private var thumbnail: UIImage?

    /// The site's poster, if there is one.
    ///
    /// Tried first, and the frame is the fallback rather than the source. A
    /// frame only exists once something has played long enough to grab one, and
    /// it sits in Caches where the system evicts it whenever it likes - which
    /// is why most of these cards were showing a glyph.
    private var posterURL: URL? { entry.poster.flatMap(URL.init(string:)) }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(PanuraTheme.surfaceVariant)

            if let posterURL {
                // The same view Watch Later draws: the poster, the page's own
                // picture when that will not load, and a portrait one fitted
                // over a blur of itself.
                PosterThumb(
                    url: posterURL,
                    alternate: entry.posterAlt.flatMap(URL.init(string:)),
                    fallback: entry.isLocal ? "film.fill" : "link",
                    width: 140, height: 90, corner: 12
                )
            } else {
                grabbedFrame
            }

            if !entry.isExpired {
                Image(systemName: "play.circle.fill")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let left = entry.isUpNext ? "Next episode" : entry.timeLeftLabel {
                Text(left)
                    .font(.system(size: 10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            VStack(spacing: 0) {
                if entry.progress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.35))
                            Rectangle()
                                .fill(PanuraTheme.accent)
                                .frame(width: geo.size.width * entry.progress)
                        }
                    }
                    .frame(height: 3)
                }
                Text(entry.title)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PanuraTheme.background.opacity(0.75))
            }
        }
        .frame(width: 140, height: 90)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        // Faded, and saying so. A dead link is still worth keeping - the page
        // behind it usually works - but it should not look like something
        // that will play when pressed.
        .opacity(entry.isExpired ? 0.45 : 1)
        .overlay(alignment: .center) {
            if entry.isExpired {
                Text("Link expired")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(.black.opacity(0.7), in: Capsule())
            }
        }
        .task(id: entry.thumbnailPath) {
            guard let path = entry.thumbnailPath else { thumbnail = nil; return }
            thumbnail = await Task.detached { UIImage(contentsOfFile: path) }.value
        }
    }

    @ViewBuilder
    private var grabbedFrame: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .frame(width: 140, height: 90)
                .clipped()
        } else {
            Image(systemName: entry.isLocal ? "film.fill" : "link")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Title/URL editor for a pinned bookmark.
private struct BookmarkEditor: View {
    let entry: SiteEntry

    @ObservedObject private var store = BrowsingStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String

    init(entry: SiteEntry) {
        self.entry = entry
        _title = State(initialValue: entry.title)
        _url = State(initialValue: entry.url)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                TextField("URL", text: $url)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle("Edit Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        store.updateBookmark(
                            original: entry.url,
                            title: title.trimmingCharacters(in: .whitespaces),
                            url: url.trimmingCharacters(in: .whitespaces)
                        )
                        dismiss()
                    }
                    .disabled(title.isEmpty || url.isEmpty)
                }
            }
        }
    }
}
