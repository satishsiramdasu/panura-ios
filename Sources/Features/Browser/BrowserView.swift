import SwiftUI

/// The browser: the page, which ends where the bar begins, and what was found
/// on it.
struct BrowserView: View {
    /// An address from anywhere else in the app, cleared once it is loading.
    @Binding var pendingAddress: String?

    @StateObject private var model = BrowserModel()
    @StateObject private var saving = VideoSaving()
    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var session = BrowserSession.shared
    @ObservedObject private var playback = PlaybackSession.shared
    @ObservedObject private var picker = CastPicker.shared
    @Environment(\.destinationIsActive) private var isActive
    @Environment(\.playingCardShown) private var playingCard
    @Environment(\.barFoot) private var foot

    @State private var showFound = false
    /// The page's list has opened by itself once, and will not again.
    @State private var offered = false
    /// What a sheet leads to, once it is gone: nothing opens over one leaving.
    @State private var afterSheet: (() -> Void)?
    /// The video that asked for a TV when there was none.
    @State private var pendingCast: MediaItem?
    @State private var showOptions = false
    @State private var showAddress = false
    @State private var showReport = false
    @State private var toast: String?
    @AppStorage("found_tip_seen") private var tipSeen = false
    // Both are fixed when a web view is made, so a change needs a new one.
    @AppStorage("auto_play_click") private var autoPlayClick = true
    @AppStorage("ad_block") private var adBlock = true

    private var ground: Color {
        session.privateMode ? ShellMetrics.privateGround : PanuraTheme.background
    }

    private var showsTip: Bool {
        !tipSeen && offered && !model.foundVideos.isEmpty && !showFound && isActive
            && !playback.isPlayingSomething
    }

    var body: some View {
        VStack(spacing: 0) {
            page
            if playingCard { PlayingCardHost().padding(.top, 6) }
            AddressBar(inBrowser: true).padding(.bottom, foot)
        }
        .background(ground.ignoresSafeArea())
        .modifier(PageRecord(model: model))
        .onChange(of: model.foundVideos.count) { count in
            BrowserChrome.shared.foundCount = count
            // It can empty under an open sheet: the page navigates, or an
            // address turns out dead.
            if count == 0 { showFound = false }
            offerFound()
        }
        // A new page's list is a new offer. One that emptied on the same page is not.
        .onChange(of: model.navigations) { _ in offered = false }
        .onChange(of: isActive) { active in
            if !active { leave() }
            offerFound()
        }
        // The page goes quiet while a video plays in ours, and starts again when
        // the player closes.
        .onChange(of: playback.isPlayingSomething) { model.suspendPageMedia($0) }
        // The video that asked for a TV goes as soon as one answers, or is
        // forgotten when the panel closes without one.
        .onChange(of: picker.isShowing) { if !$0 { castPending() } }
        .onChange(of: cast.isConnected) { if $0 { castPending() } }
        .onChange(of: panura.isTVConnected) { if $0 { castPending() } }
        .onChange(of: pendingAddress) { _ in loadPending() }
        .onAppear {
            bindBar()
            loadPending()
        }
        // Only over the browser: this layer stays alive behind the other sections.
        .sheet(
            isPresented: Binding(get: { showFound && isActive }, set: { showFound = $0 }),
            onDismiss: sheetGone
        ) {
            FoundVideosSheet(
                model: model, saving: saving,
                onPlay: { play($0) }, onCast: { castOrConnect($0) }, onSave: { save($0) }
            )
        }
        .sheet(
            item: Binding(get: { isActive ? model.directLink : nil }, set: { model.directLink = $0 }),
            onDismiss: sheetGone
        ) { offer in
            DirectLinkSheet(
                offer: offer, saving: saving,
                onPlay: { play($0) }, onCast: { castOrConnect($0) }, onSave: { save($0) },
                onClose: { model.directLink = nil }
            )
        }
        .floatingPanel(isPresented: $showReport) {
            ReportPanel(
                pageURL: model.currentURL?.absoluteString, source: "browser",
                onSent: { toast = "Report sent" }
            )
        }
        .floatingPanel(isPresented: $showOptions) {
            PageOptions(model: model, onReport: { showReport = true }, onSay: { toast = $0 })
        }
        .fullScreenCover(isPresented: $showAddress) {
            AddressScreen(
                currentURL: model.currentURL?.absoluteString ?? "",
                currentTitle: model.pageTitle,
                onNavigate: { text in
                    withoutSheetAnimation { showAddress = false }
                    model.load(text)
                },
                onDismiss: { withoutSheetAnimation { showAddress = false } }
            )
        }
    }

    // MARK: the page

    private var page: some View {
        WebViewContainer(model: model)
            // Private browsing is another data store, which a live web view
            // cannot be given: it gets a new one, without the back list and the
            // cookies, as it should.
            .id("\(session.privateMode)-\(autoPlayClick)-\(adBlock)")
            .overlay(alignment: .top) {
                if model.isLoading, model.progress < 1 {
                    ProgressView(value: model.progress)
                        .progressViewStyle(.linear)
                        .tint(PanuraTheme.accent)
                        .frame(height: 2)
                }
            }
            .overlay { if showsTip { FoundTip { tipSeen = true } } }
            .toast($toast, foot: 12)
    }

    private func bindBar() {
        let bar = BrowserChrome.shared
        bar.openAddress = { withoutSheetAnimation { showAddress = true } }
        bar.openOptions = { showOptions = true }
        bar.showFound = {
            tipSeen = true
            showFound = true
        }
        bar.reload = { model.reload() }
        bar.stop = { model.stop() }
        bar.switchPrivate = { keepPage in
            let on = !session.privateMode
            model.setPrivateMode(on, keepingPage: keepPage)
            toast = on ? "Private browsing on" : "Private browsing off"
        }
        bar.closePage = {
            model.pauseMedia()
            // Not a blank page, which reads as a broken tab.
            model.load(SearchEngine.current.home.absoluteString)
        }
        bar.url = model.currentURL
        bar.title = model.pageTitle
    }

    private func loadPending() {
        #if DEBUG
        ScreenshotMode.prime(model)
        #endif
        guard let address = pendingAddress, !address.isEmpty else { return }
        pendingAddress = nil
        model.load(address)
    }

    private func leave() {
        model.pauseMedia()
        showOptions = false
        showFound = false
        model.directLink = nil
        saving.options = nil
    }

    // MARK: what was found

    /// Opens the list by itself the first time a page has something in it. Never
    /// over something else, and what is found while another section is in front
    /// waits for the way back.
    private func offerFound() {
        #if DEBUG
        // Only the shot that is of this sheet: on the browser's own it would
        // cover the page.
        if ScreenshotMode.isActive, ScreenshotMode.screen != "found" { return }
        #endif
        guard !model.foundVideos.isEmpty, !offered, isActive,
              !showAddress, !showReport, !showOptions, model.directLink == nil,
              !picker.controlsOpen, !picker.isShowing, !playback.isPlayingSomething
        else { return }
        offered = true
        showFound = true
    }

    private func sheetGone() {
        let next = afterSheet
        afterSheet = nil
        next?()
    }

    /// Puts away whichever sheet this was asked from, then does it.
    private func fromSheet(_ next: @escaping () -> Void) {
        afterSheet = next
        showFound = false
        model.directLink = nil
    }

    private func play(_ video: ExtractedVideo) {
        let item = model.playable(video)
        fromSheet { PlaybackSession.shared.play(item) }
    }

    /// Saved Videos opens when it has started, so there is no doubt it did.
    private func save(_ video: ExtractedVideo) {
        saving.ask(video, from: model) { fromSheet { Shell.shared.open(.saved) } }
    }

    private func castOrConnect(_ video: ExtractedVideo) {
        let item = model.playable(video)
        fromSheet {
            if !panura.isTVConnected, !cast.isConnected {
                pendingCast = item
                picker.open()
            } else if panura.isCasting || cast.isCasting {
                // As often the next thing to watch as it is a correction, so it asks.
                CastFlow.shared.pendingQueue = CastFlow.item(for: item)
            } else {
                send(item)
            }
        }
    }

    /// Asked for by a TV connecting and by the panel closing, so twice is fine.
    private func castPending() {
        guard let item = pendingCast else { return }
        pendingCast = nil
        guard panura.isTVConnected || cast.isConnected else { return }
        picker.isShowing = false
        send(item)
    }

    private func send(_ item: MediaItem) {
        CastFlow.shared.replace(with: [CastFlow.item(for: item)])
        picker.controlsOpen = true
    }
}

/// Keeps the bar and the history told of the page that is open.
private struct PageRecord: ViewModifier {
    @ObservedObject var model: BrowserModel
    private let store = BrowsingStore.shared

    init(model: BrowserModel) { self.model = model }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.currentURL) { url in
                BrowserChrome.shared.url = url
                // No title yet: at this instant it is still the last page's.
                record(url, title: "")
            }
            // WebKit has the title after the page is there.
            .onChange(of: model.pageTitle) { title in
                BrowserChrome.shared.title = title
                if !title.isEmpty { record(model.currentURL, title: title) }
            }
            .onChange(of: model.isLoading) { BrowserChrome.shared.loading = $0 }
            .onChange(of: model.posterURL) { poster in
                guard let url = model.currentURL else { return }
                store.recordPoster(url: url, poster: poster, alternate: model.posterFallbackURL)
            }
            .onChange(of: model.failedPage) { failed in
                if let failed, !failed.wasOpen { store.visitFailed(url: failed.url) }
            }
    }

    private func record(_ url: URL?, title: String) {
        guard let url, !SearchEngine.isFrontPage(url), url != model.failedPage?.url else { return }
        store.recordVisit(url: url, title: title)
    }
}
