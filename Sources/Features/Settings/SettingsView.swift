import SwiftUI

/// Settings root, structured like Android's `GeneralPreferencesScreen`: a short
/// list of sections, each row naming a screen and saying what is in it. Nothing
/// is set here — the root is a map, and every switch lives on the screen it
/// belongs to.
/// A settings screen that something outside Settings can ask for by name.
///
/// Every row on the root is one of these, so the navigation stack's `path` is
/// the complete truth about where it is — which is what lets the browser send
/// someone straight to Browser settings from wherever they left it.
enum SettingsScreen: Hashable {
    // No `detection`: those settings moved under Web Browser, where the
    // switch they all depend on already lived. A screen of its own put the
    // app's most specialised options at the same level as "Playback".
    case browser, playback, subtitles, gestures, localVideos, about, support

    /// What the header says while this screen is open. Held here rather than on
    /// each screen because the header is drawn by the stack, not by the screen.
    var title: String {
        switch self {
        case .browser: return "Web Browser"
        case .playback: return "Playback"
        case .subtitles: return "Subtitles"
        case .gestures: return "Gestures"
        case .localVideos: return "Local Videos"
        case .about: return "About"
        case .support: return "Support"
        }
    }
}

/// The header every level of Settings wears.
///
/// Settings is a sheet now, and a sheet has no bar of its own — which is what
/// was wrong before: the root hid the navigation bar to wear the app's header,
/// and every screen pushed on top of it got the system bar back, so going one
/// level in changed the shape of the top of the screen.
///
/// Back on the left, close on the right, title in the middle, and the two
/// controls are the same circle so neither reads as more important than the
/// other. The left circle is still drawn when there is nothing to go back to —
/// as empty space, so the title stays in the middle of the screen rather than
/// shifting a hair each time a screen is pushed.
struct SettingsHeader: View {
    let title: String
    /// nil at the root.
    var onBack: (() -> Void)?
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                GlassCircleButton(systemImage: "chevron.left", label: "Back", action: onBack)
            }
            Spacer(minLength: 0)

            SheetCloseButton(.standalone, action: onClose)
        }
        // Bold on every level, centred in the mark's row.
        .overlay {
            Text(title)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 100)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(PanuraTheme.background)
    }

}

struct SettingsView: View {
    /// Set by whoever opened Settings to land somewhere other than the root.
    /// Cleared once acted on, so Back returns to the root rather than bouncing
    /// straight in again.
    var deepLink: Binding<SettingsScreen?> = .constant(nil)
    /// Clear Data lives here now, not in the app menu.
    var onClearData: () -> Void = {}

    @State private var confirmReset = false
    @State private var didReset = false
    /// The one switch on the root — see the section it is in.
    @State private var path: [SettingsScreen] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            // Unanimated: opening Browser settings from the browser should land
            // there, not show the root list sliding past on the way. The root
            // stays underneath, so Back still means what it says.
            .onChange(of: deepLink.wrappedValue) { goTo($0) }
            .onAppear { goTo(deepLink.wrappedValue) }
    }

    /// Replaces the path rather than appending to it — whatever screen was left
    /// open last time goes, which is the bug this exists to fix.
    private func goTo(_ screen: SettingsScreen?) {
        guard let screen else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { path = [screen] }
        deepLink.wrappedValue = nil
    }

    private var content: some View {
        NavigationStack(path: $path) {
            List {
                Section("Settings") {
                    PreferenceLink(
                        title: "Web Browser",
                        description: "Hide distractions, private browsing, finding videos",
                        icon: "globe",
                        value: SettingsScreen.browser
                    )

                    PreferenceLink(
                        title: "Playback",
                        description: "Resume, next episode, background play, speed",
                        icon: "play.circle",
                        value: SettingsScreen.playback
                    )

                    PreferenceLink(
                        title: "Subtitles",
                        description: "Size, font, colour, encoding, language",
                        icon: "captions.bubble",
                        value: SettingsScreen.subtitles
                    )

                    PreferenceLink(
                        title: "Gestures",
                        description: "Swipes, taps, skip interval, sensitivity",
                        icon: "hand.draw",
                        value: SettingsScreen.gestures
                    )

                    PreferenceLink(
                        title: "Local Videos",
                        description: "How the Videos tab lists what it finds",
                        icon: "film",
                        value: SettingsScreen.localVideos
                    )
                }

                Section("More") {
                    PreferenceLink(
                        title: "About",
                        description: "Version, support, credits",
                        icon: "info.circle",
                        value: SettingsScreen.about
                    )

                    PreferenceLink(
                        title: "Support",
                        description: "Get help or report an issue",
                        icon: "ladybug",
                        value: SettingsScreen.support
                    )
                }

                Section {
                    PreferenceButton(
                        title: "Reset settings",
                        description: didReset
                            ? "Defaults restored"
                            : "Restore every setting to its default",
                        icon: didReset ? "checkmark" : "arrow.counterclockwise",
                        tint: didReset ? PanuraTheme.success : PanuraTheme.error
                    ) { confirmReset = true }
                    PreferenceButton(
                        title: "Clear data",
                        description: "History, cache, cookies and more",
                        icon: "trash",
                        tint: PanuraTheme.error
                    ) {
                        dismiss()
                        onClearData()
                    }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Reset settings keeps bookmarks, history and Continue Watching. Clear data removes what you choose.")
                }
            }
            .navigationDestination(for: SettingsScreen.self) { screen in
                Group {
                    switch screen {
                    case .browser: BrowserPreferencesView()
                    case .playback: PlaybackPreferencesView()
                    case .subtitles: SubtitlePreferencesView()
                    case .gestures: GesturePreferencesView()
                    case .localVideos: LocalVideoPreferencesView()
                    case .about: AboutView()
                    case .support: SupportView()
                    }
                }
                // The same header, one level down. Each of these screens sets
                // its own `navigationTitle`, which is what the hidden bar would
                // have shown; the header says it instead, in the same place on
                // every level.
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    SettingsHeader(title: screen.title, onBack: { path.removeLast() }) {
                        dismiss()
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PanuraTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsHeader(title: "Settings", onBack: nil) { dismiss() }
            }
            .confirmationDialog(
                "Reset settings?",
                isPresented: $confirmReset,
                titleVisibility: .visible
            ) {
                Button("Reset", role: .destructive) { reset() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Playback, browser and detection preferences go back to their defaults.")
            }
        }
        // On the stack, so screens pushed at any depth can close the sheet.
        .environment(\.closeSettings, { dismiss() })
    }

    /// Preferences only. Bookmarks, history and resume points are things the
    /// user made rather than settings, and Android's reset leaves them alone
    /// too.
    private func reset() {
        let keys = [
            "background_play", "resume_playback", Autoplay.key, "skip_interval", "default_playback_speed",
            "subtitle_size", "subtitle_color", "subtitle_background", "subtitle_bold",
            "subtitle_outline", "subtitle_font", "subtitle_encoding",
            "subtitle_embedded_styles", "preferred_subtitle_language",
            "preferred_audio_language",
            "gesture_seek", "gesture_brightness", "gesture_volume", "gesture_zoom",
            "gesture_double_tap", "gesture_long_press", "gesture_sensitivity",
            "mark_last_played", "show_extension", "videos_layout", "player_engine_mode",
            "auto_play_click", "block_page_fullscreen", "ad_block",
            "desktop_mode_default", "detection_enabled",
            // Every per-site override too: "back to defaults" that left a site
            // with detection switched off would not be back to defaults.
            "site_settings",
        ]
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        didReset = true
    }
}

// MARK: - Playback

struct PlaybackPreferencesView: View {
    /// Read by both players; when off, playback pauses on lock/background.
    @AppStorage("background_play") private var backgroundPlay = false
    /// Read by both players — resume each video from where it was left.
    @AppStorage("resume_playback") private var resumePlayback = true
    /// Next episode by itself at the end of one.
    @AppStorage(Autoplay.key) private var autoplay = true
    /// Which engine plays. Auto picks per video; the other two force one.
    @AppStorage(PlayerEngineKind.defaultsKey)
    private var playerEngine: String = PlayerEngineKind.auto.rawValue
    /// Rate every video opens at; the player's speed control overrides it.
    @AppStorage("default_playback_speed") private var defaultSpeed = 1.0

    var body: some View {
        List {
            Section {
                PreferenceToggle(
                    title: "Background playback",
                    description: "Keep audio going when you lock the screen or leave the app",
                    icon: "speaker.wave.2",
                    isOn: $backgroundPlay
                )
                PreferenceToggle(
                    title: "Resume from last position",
                    description: "Start each video where you left it",
                    icon: "arrow.clockwise",
                    isOn: $resumePlayback
                )
                PreferenceToggle(
                    title: "Autoplay",
                    description: "Go on to the next episode of a show",
                    icon: "forward.end",
                    isOn: $autoplay
                )
            } header: {
                Text("Playback")
            }

            Section {
                Picker(selection: $playerEngine) {
                    ForEach(PlayerEngineKind.allCases) { kind in
                        Text(kind.label).tag(kind.rawValue)
                    }
                } label: {
                    PreferenceLabel(
                        title: "Player",
                        description: "Which engine opens videos",
                        icon: "play.rectangle"
                    )
                }
                .pickerStyle(.menu)
                .tint(PanuraTheme.accent)
            } header: {
                Text("Engine")
            } footer: {
                Text("Auto plays videos in the Apple player, with Picture in Picture, AirPlay and HDR, and switches to VLC by itself when a video's format needs it.")
            }

            Section {
                Picker(selection: $defaultSpeed) {
                    Text("0.75×").tag(0.75)
                    Text("Normal").tag(1.0)
                    Text("1.25×").tag(1.25)
                    Text("1.5×").tag(1.5)
                } label: {
                    PreferenceLabel(
                        title: "Default speed",
                        description: "Every video starts at this rate",
                        icon: "speedometer"
                    )
                }
            } header: {
                Text("Speed")
            } footer: {
                Text("The player's own speed control still applies per video; this is only where it starts.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(PanuraTheme.background)
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
    }
}

