import SwiftUI

/// The app: the section in front, the pages over it, and the banner under both.
/// Which of them is open is `Shell`'s.
///
/// Home, the browser and this device's videos stay alive behind each other. The
/// browser has a page mid-load and what it found on it, and a look at Home must
/// not cost either.
struct RootTabView: View {
    @ObservedObject private var shell = Shell.shared
    @ObservedObject private var look = Look.shared
    @ObservedObject private var session = BrowserSession.shared
    @ObservedObject private var playback = PlaybackSession.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared
    @ObservedObject private var flow = CastFlow.shared
    @ObservedObject private var picker = CastPicker.shared
    /// When this device's videos were opened, while they are.
    @State private var videosSince: Date?
    @Environment(\.screenEdges) private var edges

    /// The address bar is on these two, so they wear the private session's colour.
    private var showsPrivate: Bool {
        session.privateMode && (shell.section == .home || shell.section == .web)
    }

    var body: some View {
        // The banner is a row under the app and not an inset on it: an inset
        // does not reach inside a `NavigationStack`, and lists ended under the ad.
        VStack(spacing: 0) {
            pages
            BannerStrip()
        }
        .environment(\.playingCardShown, PlayingCardHost.isNeeded)
        .environment(\.barFoot, AdPolicy.allowsBanner ? 0 : min(16, edges.bottom))
        .environment(\.backdropGlow, showsPrivate ? ShellMetrics.privateTint : PanuraTheme.accent)
        .pageBackdrop()
        // To the screen's edge and not the safe area's, and no taller or shorter
        // for the keyboard: bars stand on it by themselves.
        .ignoresSafeArea(.all, edges: .bottom)
        .modifier(ShellPresenters())
        .onChange(of: shell.section) { section in
            if section == .home { AdManager.shared.sectionClosed(since: videosSince) }
            videosSince = section == .videos ? Date() : nil
        }
        .onReceive(DownloadStore.shared.$presentRequest) { requested in
            guard requested else { return }
            DownloadStore.shared.presentRequest = false
            shell.open(.saved)
        }
        // Starting a cast raises its page, so a wait is never silent: a Dolby
        // Vision video can take minutes to convert.
        .onChange(of: flow.showing) { if $0 { picker.controlsOpen = true } }
        // A cast this phone serves dies when the phone locks.
        .onChange(of: PhoneRelayNotice.reason(panura: panura, chromecast: chromecast) != nil) {
            UIApplication.shared.isIdleTimerDisabled = $0
        }
        // Closing the page clears a finished attempt but never stops a
        // conversion, and is where the ad for leaving a cast is shown.
        .onChange(of: picker.controlsOpen) { open in
            guard !open else { return }
            flow.settle()
            AdManager.shared.flushQueued()
        }
        .onOpenURL { CastPicker.shared.offer($0) }
        .screenshotPlayer()
    }

    // MARK: pages

    /// Highest last: each covers the ones before it.
    private enum Level {
        case section, links, saved, library, settings, cast
    }

    /// The one on top of all that are open.
    private var front: Level {
        if picker.controlsOpen { return .cast }
        if shell.settings != nil { return .settings }
        if shell.library != nil { return .library }
        if shell.saved { return .saved }
        return shell.links ? .links : .section
    }

    private var pages: some View {
        let front = front
        return ZStack {
            layer(.home) { HomeView().id(look.key) }
            layer(.web) { BrowserView(pendingAddress: $shell.pendingAddress) }
            layer(.videos) { LocalVideosView().id(look.key) }
            // Only there while a source is open.
            if shell.section == .ftp {
                ServersView()
                    .id(look.key)
                    .modifier(Shown(isFront: front == .section))
            }

            if shell.links { StreamView().modifier(Shown(isFront: front == .links)).zIndex(2) }
            // Kept while it is closed, so a long list is where it was left.
            DownloadsPage()
                .id(look.key)
                .modifier(Shown(isOn: shell.saved, isFront: front == .saved))
                .zIndex(2.1)
            if let tab = shell.library {
                LibraryPage(tab: tab).modifier(Shown(isFront: front == .library)).zIndex(2.2)
            }
            if let request = shell.settings {
                SettingsView(start: request.screen)
                    .id(request.id)
                    .modifier(Shown(isFront: front == .settings))
                    .zIndex(2.3)
            }
            if picker.controlsOpen {
                CastSessionView()
                    .environment(\.castPageClose, { picker.controlsOpen = false })
                    .transition(.move(edge: .bottom))
                    .zIndex(3)
            }
        }
        .animation(.easeOut(duration: 0.25), value: picker.controlsOpen)
    }

    private func layer<Content: View>(
        _ section: AppDestination, @ViewBuilder content: () -> Content
    ) -> some View {
        let isOn = shell.section == section
        return content()
            .environment(\.destinationIsActive, isOn)
            .modifier(Shown(isOn: isOn, isFront: isOn && front == .section))
            .zIndex(isOn ? 1 : 0)
    }
}

/// There or not, without being taken apart. Only the page in front takes taps, a
/// swipe back, and is read out: one under it is still drawn, and its buttons
/// would answer through any gap in the page above.
private struct Shown: ViewModifier {
    var isOn = true
    let isFront: Bool

    func body(content: Content) -> some View {
        content
            .environment(\.pageInFront, isFront)
            .opacity(isOn ? 1 : 0)
            .allowsHitTesting(isFront)
            .accessibilityHidden(!isFront)
    }
}

/// What opens over the whole app.
private struct ShellPresenters: ViewModifier {
    @ObservedObject private var shell = Shell.shared
    @ObservedObject private var playback = PlaybackSession.shared
    @ObservedObject private var flow = CastFlow.shared
    @ObservedObject private var picker = CastPicker.shared

    func body(content: Content) -> some View {
        content
            // The app's one player. The ad it queues on its way out is shown
            // once this is gone: one presenter cannot hold two things.
            .fullScreenCover(item: $playback.presented, onDismiss: {
                OrientationManager.settle()
                AdManager.shared.flushQueued()
            }) {
                PlayerScreen(item: $0.item, playlist: $0.playlist).measuresScreen()
            }
            .floatingPanel(isPresented: $shell.report) { ReportPanel(source: "menu") }
            .floatingPanel(isPresented: $shell.clearData) { ClearDataPanel() }
            .floatingPanel(isPresented: $picker.isShowing) { CastPanel() }
            .floatingPanel(isPresented: Binding(
                get: { flow.pendingQueue != nil },
                set: { if !$0 { flow.pendingQueue = nil } }
            )) { BusyTVPanel() }
    }
}

/// Something is on the TV and another video wants it.
private struct BusyTVPanel: View {
    @Environment(\.closePanel) private var close
    /// Kept: closing the panel clears it.
    @State private var item = CastFlow.shared.pendingQueue

    var body: some View {
        FloatingPanel(title: "Something is already on the TV", note: item?.title) {
            PanelAction(text: "Play this instead", icon: "play") {
                close {
                    guard let item else { return }
                    CastFlow.shared.replace(with: [item])
                    CastPicker.shared.controlsOpen = true
                }
            }
            PanelAction(text: "Add to the queue", icon: "text.append") {
                close { if let item { CastFlow.shared.enqueue([item]) } }
            }
        }
    }
}

#if DEBUG
/// Opens the player over the clip bundled into a screenshot build.
///
/// Not through the videos page: reaching it that way needs the photo library,
/// and granting Photos to the simulator hung three capture runs in a row.
private struct ScreenshotPlayerPresenter: ViewModifier {
    func body(content: Content) -> some View {
        content.task {
            guard ScreenshotMode.isActive else { return }
            if let place = ScreenshotMode.place { Shell.shared.open(place) }
            await ScreenshotMode.openOverlay()
            guard ScreenshotMode.wantsPlayer, let item = ScreenshotMode.demoItem else { return }
            PlaybackSession.shared.play(item, playlist: ScreenshotMode.demoPlaylist)
        }
    }
}
#endif

private extension View {
    /// Itself in release builds.
    @ViewBuilder
    func screenshotPlayer() -> some View {
        #if DEBUG
        modifier(ScreenshotPlayerPresenter())
        #else
        self
        #endif
    }
}
