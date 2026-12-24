import SwiftUI

/// Settings, as a page over whatever was open: its pages one inside the other,
/// and one search over all of them and Help.
struct SettingsView: View {
    @ObservedObject private var shell = Shell.shared
    /// The way in, last the page in front. All of them stay drawn, so going back
    /// finds each where it was left.
    @State private var path: [SettingsScreen]
    @State private var query = ""
    /// Which question of Help is open.
    @State private var question: Int?
    @FocusState private var typing: Bool

    /// Straight at `start` when something outside asks for one page: Back then
    /// goes to where that was asked, not to a list nobody opened.
    init(start: SettingsScreen?) {
        _path = State(initialValue: [start ?? .root])
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var front: SettingsScreen { path.last ?? .root }

    var body: some View {
        InnerPage(title: searching ? SettingsScreen.root.title : front.title) {
            FloatingPage {
                ZStack {
                    ForEach(Array(path.enumerated()), id: \.offset) { index, screen in
                        let shown = index == path.count - 1 && !searching
                        page(screen)
                            .opacity(shown ? 1 : 0)
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                    }
                    if searching { results }
                }
            } bar: {
                FloatingControls(
                    home: shell.homeUnderSettings && path.count == 1 && query.isEmpty, onBack: back
                ) {
                    FloatingField(text: $query, prompt: "Search settings", focus: $typing)
                }
            }
        }
        .environment(\.openSettings, { path.append($0) })
    }

    private func back() {
        typing = false
        if !query.isEmpty {
            query = ""
        } else if path.count > 1 {
            path.removeLast()
        } else {
            shell.closeSettings()
        }
    }

    @ViewBuilder
    private func page(_ screen: SettingsScreen) -> some View {
        switch screen {
        case .root: SettingsRoot()
        case .browser: BrowserPreferencesView()
        case .playback: PlaybackPreferencesView()
        case .subtitles: SubtitlePreferencesView()
        case .gestures: GesturePreferencesView()
        case .localVideos: LocalVideoPreferencesView()
        case .help: HelpPage(open: $question)
        case .support: SupportView()
        case .about: AboutView()
        case .whatsNew: WhatsNewView()
        }
    }

    // MARK: search

    private var results: some View {
        let hits = SettingsIndex.matching(query)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if hits.isEmpty {
                    Text("Nothing in Settings or Help for “\(query.trimmingCharacters(in: .whitespaces))”")
                        .font(.subheadline)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 12)
                }
                ForEach(hits) { hit in
                    GlassGroup {
                        GlassGroupRow(
                            icon: hit.screen.icon, title: hit.title, note: hit.page, first: true,
                            action: { open(hit) }
                        )
                    }
                }
                FloatingListEnd()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func open(_ hit: SettingsHit) {
        typing = false
        query = ""
        if let asked = hit.question { question = asked }
        if front != hit.screen { path.append(hit.screen) }
    }
}

// MARK: - the first page

private struct SettingsRoot: View {
    @ObservedObject private var look = Look.shared
    @State private var resetting = false
    @State private var didReset = false

    var body: some View {
        SettingsList {
            SettingsSection {
                SettingsPageRow(
                    screen: .browser, title: "Web Browser",
                    note: "Hide distractions, desktop mode, clear data", icon: "globe", first: true
                )
                SettingsPageRow(
                    screen: .localVideos, title: "Internal Storage",
                    note: "What each video in the list shows", icon: "folder"
                )
            }
            SettingsSection(title: "Player") {
                SettingsPageRow(
                    screen: .playback, title: "Playback",
                    note: "Resume, speed, background play, engine", icon: "play.circle", first: true
                )
                SettingsPageRow(
                    screen: .gestures, title: "Gestures",
                    note: "Swipes, taps, skip interval, sensitivity", icon: "hand.draw"
                )
                SettingsPageRow(
                    screen: .subtitles, title: "Subtitles",
                    note: "Size, font, colour, encoding, language", icon: "captions.bubble"
                )
            }
            SettingsSection(title: "Appearance") {
                SettingsChoiceRow(
                    icon: "circle.lefthalf.filled", title: "Theme",
                    note: look.colors == .darkest
                        ? "Black. Saves battery on OLED screens" : "Dark grey, softer than black",
                    first: true,
                    choices: AppColors.allCases.map { ($0.title, $0) },
                    selection: $look.colors
                )
                SettingsChoiceRow(
                    icon: "paintbrush", title: "Style",
                    note: look.flat
                        ? "Plain surfaces, lightest on the phone" : "Glass, a soft glow and shadows",
                    choices: [("Glossy", false), ("Flat", true)],
                    selection: $look.flat
                )
            }
            SettingsSection(title: "Help & About") {
                SettingsPageRow(
                    screen: .help, title: "Help",
                    note: "Answers to what goes wrong most often", icon: "questionmark.circle", first: true
                )
                SettingsPageRow(
                    screen: .support, title: "Support", note: "Get help or report an issue", icon: "ladybug"
                )
                SettingsPageRow(
                    screen: .about, title: "About", note: "Version, updates, privacy policy", icon: "info.circle"
                )
            }
            SettingsSection(
                title: "Data",
                footer: "Reset keeps shortcuts, history and Continue Watching. Clear data removes what you choose."
            ) {
                GlassGroupRow(
                    icon: didReset ? "checkmark" : "arrow.counterclockwise", title: "Reset settings",
                    note: didReset ? "Defaults restored" : "Restore every setting to its default",
                    first: true, action: { resetting = true }
                )
                GlassGroupRow(
                    icon: "trash", title: "Clear data", note: "History, cache, cookies and more",
                    action: { Shell.shared.open(.clearData) }
                )
            }
        }
        .confirmPanel(
            isPresented: $resetting, title: "Reset settings?",
            text: "Playback, browser, subtitle and appearance settings go back to their defaults.",
            action: "Reset", icon: "arrow.counterclockwise", onConfirm: reset
        )
    }

    /// Preferences only: shortcuts, history and resume points are things
    /// somebody made, and Android's reset leaves them alone too.
    private func reset() {
        let keys = [
            "background_play", "resume_playback", Autoplay.key, "skip_interval", "default_playback_speed",
            "subtitle_size", "subtitle_color", "subtitle_background", "subtitle_bold",
            "subtitle_outline", "subtitle_font", "subtitle_encoding", SubtitlePosition.key,
            "subtitle_embedded_styles", "preferred_subtitle_language",
            "preferred_audio_language",
            "gesture_seek", "gesture_brightness", "gesture_volume", "gesture_zoom",
            "gesture_double_tap", "gesture_long_press", "gesture_sensitivity",
            "mark_last_played", "show_extension", "videos_layout", "player_engine_mode",
            "auto_play_click", "block_page_fullscreen", "ad_block",
            "desktop_mode_default", "detection_enabled",
            // Every site's own too: defaults that left one site with detection
            // off would not be defaults.
            "site_settings",
        ]
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        look.reset()
        didReset = true
    }
}

// MARK: - playback

struct PlaybackPreferencesView: View {
    /// Read by both players; off, playback pauses on lock and in the background.
    @AppStorage("background_play") private var backgroundPlay = false
    /// Read by both players: each video starts where it was left.
    @AppStorage("resume_playback") private var resumePlayback = true
    @AppStorage(Autoplay.key) private var autoplay = true
    /// Which engine plays. Auto picks per video; the other two force one.
    @AppStorage(PlayerEngineKind.defaultsKey)
    private var playerEngine: String = PlayerEngineKind.auto.rawValue
    @AppStorage("default_playback_speed") private var defaultSpeed = 1.0

    var body: some View {
        SettingsList {
            SettingsSection {
                GlassSwitchRow(
                    icon: "arrow.clockwise", title: "Resume from last position",
                    note: "Start each video where you left it", first: true, isOn: $resumePlayback
                )
                GlassSwitchRow(
                    icon: "speaker.wave.2", title: "Background playback",
                    note: "Keep audio going when you lock the screen or leave the app", isOn: $backgroundPlay
                )
                GlassSwitchRow(
                    icon: "forward.end", title: "Autoplay",
                    note: "Go on to the next episode of a show", isOn: $autoplay
                )
                SettingsMenuRow(
                    icon: "speedometer", title: "Default speed",
                    note: "Every video starts at this rate",
                    choices: [("0.75×", 0.75), ("Normal", 1.0), ("1.25×", 1.25), ("1.5×", 1.5)],
                    selection: $defaultSpeed
                )
            }
            SettingsSection(
                title: "Engine",
                footer: "Auto plays videos in the Apple player, with Picture in Picture, AirPlay and HDR, and switches to VLC by itself when a video's format needs it."
            ) {
                SettingsChoiceRow(
                    icon: "play.rectangle", title: "Player", note: "Which engine opens videos", first: true,
                    choices: PlayerEngineKind.allCases.map { ($0.label, $0.rawValue) },
                    selection: $playerEngine
                )
            }
        }
    }
}
