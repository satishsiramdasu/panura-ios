import SwiftUI
import UniformTypeIdentifiers

/// What goes inside each panel. The order inside them is Android's; what iOS
/// has and Android does not — audio delay, subtitle colour — sits with the
/// settings it belongs to.
struct PlayerPanelContent<Model: PlayerEngine>: View {
    @ObservedObject var model: Model
    let kind: PlayerPanelKind
    let playlist: PlayerPlaylist?
    let onAspect: (PlayerAspectMode) -> Void
    let onPlay: (Int) -> Void

    var body: some View {
        switch kind {
        case .settings: PlayerSettingsPanel()
        case .sleep: SleepPanel(model: model)
        case .equalizer: EqualizerPanel(model: model)
        case .audio: AudioPanel(model: model)
        case .subtitles: SubtitlePanel(model: model)
        case .quality: qualities
        case .speed: SpeedPanel(model: model)
        case .aspect: aspects
        case .playlist:
            if let playlist {
                PlaylistPanel(playlist: playlist, queue: playlist.queue, onPlay: onPlay)
            }
        }
    }

    private var qualities: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.qualities) { quality in
                PanelRadio(
                    title: quality.detailLabel(durationSeconds: model.totalSeconds),
                    selected: model.currentQualityId == quality.id
                ) { model.selectQuality(quality) }
            }
        }
    }

    private var aspects: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(PlayerAspectMode.allCases) { mode in
                PanelRadio(title: mode.label, selected: model.aspect == mode, icon: mode.icon) {
                    onAspect(mode)
                }
            }
        }
    }
}

// MARK: - Speed

private struct SpeedPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model

    private let slowest: Float = 0.2
    private let presets: [Float] = [0.2, 0.5, 0.75, 1, 1.5, 2, 2.5, 3, 3.5, 4]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelStepper(
                value: String(format: "%g×", Double(model.rate)),
                canReset: model.rate != 1,
                onMinus: { change(by: -0.1) },
                onPlus: { change(by: 0.1) },
                onReset: { model.setRate(1) }
            )
            Slider(
                value: Binding(
                    get: { min(model.rate, model.maxRate) },
                    set: { set($0) }
                ),
                in: slowest...model.maxRate
            )
            .accessibilityLabel("Playback speed")
            PanelChips(
                values: presets,
                columns: 5,
                selected: model.rate,
                enabled: { $0 <= model.maxRate },
                label: { String(format: "%g×", Double($0)) },
                action: { model.setRate($0) }
            )
            if model.maxRate < 4 {
                Text("This video can be played at up to 2×.")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
    }

    private func change(by step: Float) { set(model.rate + step) }

    /// To the nearest tenth, and only when that is a new one: the slider
    /// reports every point it passes.
    private func set(_ value: Float) {
        let tenth = (min(max(value, slowest), model.maxRate) * 10).rounded() / 10
        if tenth != model.rate { model.setRate(tenth) }
    }
}

// MARK: - Sleep timer

private struct SleepPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model

    var body: some View {
        if let left = model.sleepRemaining {
            VStack(spacing: 6) {
                Text(PlayerClock.format(Double(left)))
                    .font(.system(size: 44, weight: .semibold).monospacedDigit())
                    .foregroundStyle(PanuraTheme.accent)
                Text("remaining").font(.subheadline).foregroundStyle(Color.white.opacity(0.6))
                Button { model.cancelSleepTimer() } label: {
                    Text("Cancel Timer")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 20)
                        .frame(height: 40)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(PanuraTheme.accent)
                .padding(.top, 10)
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set timer to pause playback")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.6))
                PanelChips(
                    values: [15, 30, 45, 60, 90],
                    columns: 3,
                    selected: nil,
                    label: { "\($0) min" },
                    action: { model.startSleepTimer(minutes: $0) }
                )
            }
        }
    }
}

// MARK: - Equalizer

private struct EqualizerPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model

    private var current: PlayerEqualizer { model.equalizer }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PanelToggle(
                title: "Enabled",
                isOn: Binding(
                    get: { current.enabled },
                    set: { on in change { $0.enabled = on } }
                )
            )
            HStack(spacing: 0) {
                ForEach(PlayerEqualizer.labels.indices, id: \.self) { i in
                    BandSlider(label: PlayerEqualizer.labels[i], value: current.gains[i]) { gain in
                        guard current.gains[i] != gain else { return }
                        change { $0.gains[i] = gain }
                    }
                }
            }
            .disabled(!current.enabled)
            .opacity(current.enabled ? 1 : 0.4)

            PanelHeading("Preset")
            PanelChips(
                values: PlayerEqualizer.presets.map { $0.name },
                columns: 3,
                selected: PlayerEqualizer.presets.first { $0.gains == current.gains }?.name,
                enabled: { _ in current.enabled },
                label: { $0 },
                action: { name in
                    guard let preset = PlayerEqualizer.presets.first(where: { $0.name == name }) else { return }
                    change { $0.gains = preset.gains }
                }
            )
        }
    }

    private func change(_ edit: (inout PlayerEqualizer) -> Void) {
        var next = current
        edit(&next)
        model.setEqualizer(next)
    }
}

/// One upright band, −15 to +15 dB.
private struct BandSlider: View {
    let label: String
    let value: Double
    let onChange: (Double) -> Void

    private let height: CGFloat = 130
    private let thumb: CGFloat = 18

    private var range: ClosedRange<Double> { PlayerEqualizer.range }
    private var fraction: CGFloat {
        CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(String(format: "%+.0f", value)).font(.caption2.monospacedDigit())
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.white.opacity(0.2)).frame(width: 4, height: height)
                Capsule().fill(PanuraTheme.accent).frame(width: 4, height: height * fraction)
                Circle()
                    .fill(PanuraTheme.accent)
                    .frame(width: thumb, height: thumb)
                    .offset(y: thumb / 2 - height * fraction)
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .contentShape(Rectangle())
            // Over the panel's own scrolling, which runs the same way.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let up = 1 - min(1, max(0, drag.location.y / height))
                    onChange((range.lowerBound + Double(up) * (range.upperBound - range.lowerBound)).rounded())
                }
            )
            Text(label).font(.caption2).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%.0f decibels", value))
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 1 : -1
            onChange(min(range.upperBound, max(range.lowerBound, value + step)))
        }
    }
}

// MARK: - Audio

private struct AudioPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model
    @AppStorage("preferred_audio_language") private var language = ""
    @State private var choosingLanguage = false

    var body: some View {
        if choosingLanguage {
            LanguageList(title: "Preferred audio language", selection: $language) { choosingLanguage = false }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if model.audioTracks.isEmpty {
                    Text("No audio tracks").foregroundStyle(Color.white.opacity(0.6)).padding(.vertical, 10)
                }
                ForEach(model.audioTracks) { track in
                    PanelRadio(title: track.name, selected: model.currentAudioId == track.id) {
                        model.selectAudio(track.id)
                    }
                }
                if model.supportsAudioOff {
                    PanelRadio(title: "Disable", selected: model.currentAudioId < 0) { model.selectAudio(-1) }
                }

                PanelDivider()
                PanelHeading("Audio Settings")
                PanelAction(
                    title: "Preferred audio language",
                    note: language.isEmpty ? "None" : language,
                    trailing: "Change"
                ) { choosingLanguage = true }

                if model.supportsAudioDelay {
                    PanelStepper(
                        title: "Audio delay",
                        note: "Positive values play the audio later than the picture.",
                        value: PanelValue.delay(model.audioDelayMs),
                        canReset: model.audioDelayMs != 0,
                        onMinus: { model.adjustAudioDelay(-50) },
                        onPlus: { model.adjustAudioDelay(50) },
                        onReset: { model.adjustAudioDelay(-model.audioDelayMs) }
                    )
                }
                if model.supportsAudioBoost {
                    PanelText(title: "Volume boost").padding(.top, 8).padding(.bottom, 8)
                    PanelChips(
                        values: [100, 125, 150, 175, 200],
                        columns: 5,
                        selected: model.audioBoost,
                        label: { $0 == 100 ? "Off" : "\($0)%" },
                        action: { model.setAudioBoost($0) }
                    )
                }
            }
        }
    }
}

// MARK: - Subtitles

private struct SubtitlePanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model
    @AppStorage("preferred_subtitle_language") private var language = ""
    @AppStorage("subtitle_size") private var size = 24
    @AppStorage("subtitle_color") private var color = 0xFFFFFF
    @AppStorage("subtitle_background") private var background = false
    @AppStorage("subtitle_bold") private var bold = false
    @AppStorage("subtitle_font") private var font = ""
    @AppStorage("subtitle_encoding") private var encoding = ""
    @AppStorage("subtitle_embedded_styles") private var embeddedStyles = true

    /// A list too long for the panel takes it over while it is being read.
    private enum Page { case main, language, font, encoding }
    @State private var page = Page.main
    @State private var importing = false

    var body: some View {
        switch page {
        case .language:
            LanguageList(title: "Preferred subtitle language", selection: $language) { page = .main }
        case .font:
            ChoiceList(title: "Subtitle font", choices: SubtitlePreferencesView.fonts, selection: $font) {
                page = .main
            }
        case .encoding:
            ChoiceList(
                title: "Subtitle text encoding",
                choices: SubtitlePreferencesView.encodings,
                selection: $encoding
            ) { page = .main }
        case .main:
            main.fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes) { result in
                if case let .success(url) = result { open(url) }
            }
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.subtitleTracks) { track in
                PanelRadio(title: track.name, selected: model.currentSubtitleId == track.id) {
                    model.selectSubtitle(track.id)
                }
            }
            PanelRadio(title: "Disable", selected: model.currentSubtitleId < 0) { model.selectSubtitle(-1) }
            PanelAction(title: "Open local subtitle") { importing = true }

            if model.supportsSubtitleDelay {
                PanelStepper(
                    title: "Delay",
                    note: "Positive values show each line later.",
                    value: PanelValue.delay(model.subtitleDelayMs),
                    canReset: model.subtitleDelayMs != 0,
                    onMinus: { model.adjustSubtitleDelay(-50) },
                    onPlus: { model.adjustSubtitleDelay(50) },
                    onReset: { model.adjustSubtitleDelay(-model.subtitleDelayMs) }
                )
            }

            PanelDivider()
            PanelHeading("Subtitle Settings")
            PanelAction(
                title: "Preferred subtitle language",
                note: language.isEmpty ? "None" : language,
                trailing: "Change"
            ) { page = .language }
            PanelAction(
                title: "Subtitle text encoding",
                note: Self.name(of: encoding, in: SubtitlePreferencesView.encodings),
                trailing: "Change"
            ) { page = .encoding }
            PanelAction(
                title: "Subtitle font",
                note: Self.name(of: font, in: SubtitlePreferencesView.fonts),
                trailing: "Change"
            ) { page = .font }
            PanelToggle(title: "Bold subtitle text", isOn: $bold)
            PanelText(title: "Subtitle text size").padding(.vertical, 8)
            PanelChips(
                values: [16, 24, 34, 44],
                columns: 4,
                selected: size,
                label: { [16: "Small", 24: "Medium", 34: "Large", 44: "Largest"][$0] ?? "\($0)" },
                action: { size = $0 }
            )
            PanelText(title: "Subtitle colour").padding(.top, 12).padding(.bottom, 8)
            PanelChips(
                values: [0xFFFFFF, 0xFFFF00, 0x00FFFF, 0xBBBBBB],
                columns: 4,
                selected: color,
                label: {
                    [0xFFFFFF: "White", 0xFFFF00: "Yellow", 0x00FFFF: "Cyan", 0xBBBBBB: "Grey"][$0] ?? ""
                },
                action: { color = $0 }
            )
            PanelToggle(title: "Subtitle background", isOn: $background).padding(.top, 6)
            PanelToggle(
                title: "Embedded styles",
                note: "Use the fonts, colours and positions a subtitle file carries",
                isOn: $embeddedStyles
            )
        }
    }

    private static var fileTypes: [UTType] {
        ["srt", "vtt", "ass", "ssa", "ttml", "sub"].compactMap { UTType(filenameExtension: $0) } + [.text, .data]
    }

    private static func name(of value: String, in choices: [(String, String)]) -> String {
        choices.first { $0.1 == value }?.0 ?? value
    }

    /// Copied first. The picked file is only readable while this holds it open,
    /// and the engine reads it later, and again on every reopen.
    private func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("subtitles", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        } catch { return }
        model.addSubtitle(file: copy)
    }
}

// MARK: - Player settings

/// The settings about playing, within reach of the video they are about. The
/// same keys the Settings screen writes, so the two can never disagree.
///
/// Not the engine: changing it here would tear down the video being watched.
private struct PlayerSettingsPanel: View {
    @AppStorage("resume_playback") private var resume = true
    @AppStorage("default_playback_speed") private var defaultSpeed = 1.0
    @AppStorage("background_play") private var background = false
    @AppStorage("gesture_volume") private var volume = true
    @AppStorage("gesture_brightness") private var brightness = true
    @AppStorage("gesture_seek") private var seek = true
    @AppStorage("gesture_zoom") private var zoom = true
    @AppStorage("gesture_double_tap") private var doubleTap = true
    @AppStorage("gesture_long_press") private var longPress = true
    @AppStorage("gesture_sensitivity") private var sensitivity = 1.0
    @AppStorage("skip_interval") private var skipInterval = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelHeading("Playback")
            PanelToggle(title: "Resume", note: "Start each video where you left it", isOn: $resume)
            PanelText(title: "Default playback speed").padding(.vertical, 8)
            PanelChips(
                values: [0.75, 1.0, 1.25, 1.5],
                columns: 4,
                selected: defaultSpeed,
                label: { String(format: "%g×", $0) },
                action: { defaultSpeed = $0 }
            )
            PanelToggle(
                title: "Background play",
                note: "Keep audio going when you lock the screen or leave the app",
                isOn: $background
            )
            .padding(.top, 6)

            PanelHeading("Gestures")
            PanelToggle(title: "Volume gesture", note: "Adjust volume by swiping vertically", isOn: $volume)
            PanelToggle(
                title: "Brightness gesture",
                note: "Adjust brightness by swiping vertically",
                isOn: $brightness
            )
            PanelToggle(
                title: "Seek gesture",
                note: "Swipe horizontally to seek forwards or backwards",
                isOn: $seek
            )
            PanelToggle(title: "Zoom gesture", note: "Pinch to zoom the video", isOn: $zoom)
            PanelToggle(title: "Double tap gesture", note: "Tap either side to jump", isOn: $doubleTap)
            PanelText(title: "Seek increment").padding(.vertical, 8)
            PanelChips(
                values: [10, 15, 30],
                columns: 3,
                selected: skipInterval,
                label: { "\($0) seconds" },
                action: { skipInterval = $0 }
            )
            PanelToggle(title: "Long press gesture", note: "Long press to play at 2× speed", isOn: $longPress)
                .padding(.top, 6)
            PanelText(title: "Gesture sensitivity").padding(.vertical, 8)
            PanelChips(
                values: [0.6, 1.0, 1.6],
                columns: 3,
                selected: sensitivity,
                label: { $0 < 1 ? "Low" : ($0 > 1 ? "High" : "Normal") },
                action: { sensitivity = $0 }
            )
        }
    }
}

// MARK: - Now playing

private struct PlaylistPanel: View {
    let playlist: PlayerPlaylist
    @ObservedObject var queue: PlayerQueue
    let onPlay: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(queue.order, id: \.self) { item in
                    row(item)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                }
                // Hold a row and drag it, as on Android. No edit mode needed.
                .onMove { queue.order.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear { proxy.scrollTo(queue.index, anchor: .center) }
        }
    }

    private func row(_ item: Int) -> some View {
        let info = playlist.row(item)
        let current = item == queue.index
        return HStack(spacing: 8) {
            Button { onPlay(item) } label: {
                HStack(spacing: 12) {
                    PosterThumb(url: info.imageURL, image: info.image, width: 88, height: 50, corner: 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                            .font(.subheadline)
                            .foregroundStyle(current ? PanuraTheme.accent : Color.white)
                            .lineLimit(2)
                        if let duration = info.duration {
                            Text(duration)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.6))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Not on the one that is playing: it has to be somewhere in the
            // list for next and previous to mean anything.
            if !current {
                Button { withAnimation { queue.remove(item) } } label: {
                    PlayerIcon("close", size: 20).frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 10).fill(current ? Color.white.opacity(0.08) : Color.clear)
        )
    }
}

// MARK: - Lists that take a panel over

private struct LanguageList: View {
    let title: String
    @Binding var selection: String
    let onDone: () -> Void

    var body: some View {
        ChoiceList(
            title: title,
            choices: [("None", "")] + PlayerLanguages.common.map { ($0, $0) },
            selection: $selection,
            onDone: onDone
        )
    }
}

private struct ChoiceList: View {
    let title: String
    let choices: [(String, String)]
    @Binding var selection: String
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onDone) {
                HStack(spacing: 10) {
                    PlayerIcon("arrow_left")
                    Text(title).font(.headline)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Back")

            ForEach(choices, id: \.1) { name, value in
                PanelRadio(title: name, selected: selection == value) {
                    selection = value
                    onDone()
                }
            }
        }
    }
}

private enum PanelValue {
    static func delay(_ ms: Int) -> String {
        ms == 0 ? "0 ms" : String(format: "%+d ms", ms)
    }
}
