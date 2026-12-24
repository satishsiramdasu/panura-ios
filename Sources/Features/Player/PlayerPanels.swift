import SwiftUI

/// What each card over the video holds. What iOS has and Android does not, audio
/// delay and the volume boost's steps, sits with the settings it belongs to.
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
        case .aspect: AspectPanel(selected: model.aspect, onPick: onAspect)
        case .playlist:
            if let playlist {
                PlaylistPanel(playlist: playlist, queue: playlist.queue, onPlay: onPlay)
            }
        }
    }
}

// MARK: - Zoom

private struct AspectPanel: View {
    let selected: PlayerAspectMode
    let onPick: (PlayerAspectMode) -> Void
    @Environment(\.closePlayerPanel) private var close

    var body: some View {
        PlayerCard(title: "Video zoom") {
            ForEach(PlayerAspectMode.allCases) { mode in
                PanelRadio(title: mode.label, selected: mode == selected) {
                    onPick(mode)
                    close()
                }
            }
        }
    }
}

// MARK: - Sleep timer

private struct SleepPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model
    @Environment(\.closePlayerPanel) private var close

    var body: some View {
        PlayerCard(title: "Sleep timer") {
            HStack(spacing: 6) {
                if let left = model.sleepRemaining {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(PlayerClock.format(Double(left)))
                            .font(.title.weight(.semibold).monospacedDigit())
                            .foregroundStyle(PanuraTheme.accent)
                        Text("remaining").font(.footnote).foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    choice("Cancel timer") { model.cancelSleepTimer() }
                        .frame(width: 130)
                } else {
                    ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
                        choice("\(minutes) min") { model.startSleepTimer(minutes: minutes) }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    private func choice(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            close()
        } label: {
            Text(label)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .buttonGlass(GlassShape.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Equalizer

private struct EqualizerPanel<Model: PlayerEngine>: View {
    @ObservedObject var model: Model

    private var current: PlayerEqualizer { model.equalizer }

    var body: some View {
        PlayerCard(title: "Equalizer") {
            Toggle(
                "Equalizer",
                isOn: Binding(get: { current.enabled }, set: { on in change { $0.enabled = on } })
            )
            .labelsHidden()
        } content: {
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(PlayerEqualizer.labels.indices, id: \.self) { i in
                        BandSlider(label: PlayerEqualizer.labels[i], value: current.gains[i]) { gain in
                            guard current.gains[i] != gain else { return }
                            change { $0.gains[i] = gain }
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(PlayerEqualizer.presets.indices, id: \.self) { index in
                        preset(index)
                    }
                }
            }
            .padding(.horizontal, 8)
            .disabled(!current.enabled)
            .opacity(current.enabled ? 1 : 0.4)
        }
    }

    private func preset(_ index: Int) -> some View {
        let preset = PlayerEqualizer.presets[index]
        let on = PlayerEqualizer.presets.firstIndex { $0.gains == current.gains } == index
        return Button { change { $0.gains = preset.gains } } label: {
            Text(preset.name)
                .font(.footnote.weight(.medium))
                .foregroundStyle(on ? PanuraTheme.accent : PanuraTheme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 6)
                .frame(height: 34)
                .background(Color.white.opacity(on ? 0.12 : 0))
                .glass(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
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

    private let height: CGFloat = 120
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
            // Over the card's own scrolling, which runs the same way.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let up = 1 - min(1, max(0, drag.location.y / height))
                    onChange((range.lowerBound + Double(up) * (range.upperBound - range.lowerBound)).rounded())
                }
            )
            Text(label).font(.caption2).foregroundStyle(PanuraTheme.onSurfaceVariant).lineLimit(1)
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
        PlayerCard(
            title: choosingLanguage ? "Preferred audio language" : "Audio settings",
            onBack: choosingLanguage ? { choosingLanguage = false } : nil
        ) {
            if choosingLanguage {
                PanelPicker(choices: PanelValue.languages, selected: language) {
                    language = $0
                    choosingLanguage = false
                }
            } else {
                PanelRow(title: "Preferred language", value: language.isEmpty ? "None" : language) {
                    choosingLanguage = true
                }
                if model.supportsAudioDelay {
                    PanelStepper(
                        title: "Audio delay", value: PanelValue.delay(model.audioDelayMs),
                        changed: model.audioDelayMs != 0,
                        onMinus: { model.adjustAudioDelay(-50) },
                        onPlus: { model.adjustAudioDelay(50) },
                        onReset: { model.adjustAudioDelay(-model.audioDelayMs) }
                    )
                }
                if model.supportsAudioBoost {
                    PanelSlider(
                        title: "Volume boost", label: model.audioBoost == 100 ? "Off" : "\(model.audioBoost)%",
                        value: Binding(get: { model.audioBoost }, set: { model.setAudioBoost($0) }),
                        range: 100...200, step: 25, standard: 100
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
    @AppStorage("subtitle_outline") private var outline = 4
    @AppStorage(SubtitlePosition.key) private var position = SubtitlePosition.standard
    @AppStorage("subtitle_encoding") private var encoding = ""
    @AppStorage("subtitle_embedded_styles") private var embeddedStyles = true

    /// A list too long for the card takes it over while it is being read.
    private enum Page: String {
        case language = "Preferred language"
        case font = "Font"
        case encoding = "Text encoding"
    }

    @State private var page: Page?
    @State private var tab = 0

    /// Without a delay to set there is nothing about timing.
    private var tabs: [String] { model.supportsSubtitleDelay ? ["Look", "Timing", "More"] : ["Look", "More"] }

    var body: some View {
        PlayerCard(
            title: page?.rawValue ?? "Subtitle settings",
            onBack: page == nil ? nil : { page = nil },
            tabs: tabs, tab: $tab
        ) {
            switch page {
            case .language: picker(PanelValue.languages, $language)
            case .font: picker(SubtitlePreferencesView.fonts.map { ($0.0, $0.1) }, $font)
            case .encoding: picker(SubtitlePreferencesView.encodings.map { ($0.0, $0.1) }, $encoding)
            case nil:
                // The list can get shorter while the card is open.
                switch tabs[min(tab, tabs.count - 1)] {
                case "Look": look
                case "Timing": timing
                default: more
                }
            }
        }
    }

    private func picker(
        _ choices: [(label: String, value: String)], _ selection: Binding<String>
    ) -> some View {
        PanelPicker(choices: choices, selected: selection.wrappedValue) {
            selection.wrappedValue = $0
            page = nil
        }
    }

    @ViewBuilder
    private var look: some View {
        PanelChoice(title: "Size", choices: [("S", 16), ("M", 24), ("L", 34), ("XL", 44)], selection: $size)
        PanelSlider(
            title: "Position", label: "\(position)%", value: $position, range: SubtitlePosition.range,
            step: SubtitlePosition.step, standard: SubtitlePosition.standard
        )
        colours
        PanelChoice(
            title: "Outline", choices: [("None", 0), ("Thin", 2), ("Mid", 4), ("Thick", 8)], selection: $outline
        )
        PanelRow(title: "Font", value: Self.name(of: font, in: SubtitlePreferencesView.fonts)) { page = .font }
        HStack(spacing: 6) {
            GlassChip(label: "Bold", selected: bold) { bold.toggle() }
            GlassChip(label: "Background", selected: background) { background.toggle() }
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    private var colours: some View {
        HStack(spacing: 4) {
            Text("Colour").font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(Self.colors, id: \.value) { choice in
                let on = choice.value == color
                Button { color = choice.value } label: {
                    Circle()
                        .fill(Color(hex: UInt32(choice.value)))
                        .frame(width: on ? 20 : 24, height: on ? 20 : 24)
                        .frame(width: 32, height: 32)
                        .overlay { if on { Circle().strokeBorder(PanuraTheme.accent, lineWidth: 2) } }
                        .frame(width: 42, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.leading, 8)
    }

    private var timing: some View {
        PanelStepper(
            title: "Delay", value: PanelValue.delay(model.subtitleDelayMs), changed: model.subtitleDelayMs != 0,
            onMinus: { model.adjustSubtitleDelay(-50) },
            onPlus: { model.adjustSubtitleDelay(50) },
            onReset: { model.adjustSubtitleDelay(-model.subtitleDelayMs) }
        )
    }

    @ViewBuilder
    private var more: some View {
        PanelRow(title: "Preferred language", value: language.isEmpty ? "None" : language) { page = .language }
        PanelRow(title: "Text encoding", value: Self.name(of: encoding, in: SubtitlePreferencesView.encodings)) {
            page = .encoding
        }
        PanelSwitch(title: "Use the file's own styles", isOn: $embeddedStyles)
    }

    private static var colors: [(label: String, value: Int)] {
        [("White", 0xFFFFFF), ("Yellow", 0xFFFF00), ("Cyan", 0x00FFFF), ("Grey", 0xBBBBBB)]
    }

    private static func name(of value: String, in choices: [(String, String)]) -> String {
        choices.first { $0.1 == value }?.0 ?? value
    }
}

// MARK: - Player settings

/// The settings about playing, within reach of the video they are about. The
/// same keys the Settings page writes, so the two can never disagree.
///
/// Not the engine: changing it here would tear down the video being watched.
private struct PlayerSettingsPanel: View {
    @AppStorage("resume_playback") private var resume = true
    @AppStorage(Autoplay.key) private var autoplay = true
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
    @State private var tab = 0

    var body: some View {
        PlayerCard(title: "Player settings", tabs: ["Playback", "Gestures"], tab: $tab) {
            if tab == 0 {
                PanelChoice(
                    title: "Default speed",
                    choices: [("0.75×", 0.75), ("1×", 1), ("1.25×", 1.25), ("1.5×", 1.5)], selection: $defaultSpeed
                )
                PanelSwitch(title: "Resume where you left off", isOn: $resume)
                PanelSwitch(title: "Play the next episode", isOn: $autoplay)
                PanelSwitch(title: "Background play", isOn: $background)
            } else {
                FlowLayout(spacing: 6) {
                    GlassChip(label: "Seek", selected: seek) { seek.toggle() }
                    GlassChip(label: "Volume", selected: volume) { volume.toggle() }
                    GlassChip(label: "Brightness", selected: brightness) { brightness.toggle() }
                    GlassChip(label: "Zoom", selected: zoom) { zoom.toggle() }
                    GlassChip(label: "Double tap", selected: doubleTap) { doubleTap.toggle() }
                    GlassChip(label: "Hold for 2×", selected: longPress) { longPress.toggle() }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                if doubleTap {
                    PanelChoice(
                        title: "Skip", choices: [("10 s", 10), ("15 s", 15), ("30 s", 30)], selection: $skipInterval
                    )
                }
                if seek || volume || brightness {
                    PanelChoice(
                        title: "Sensitivity", choices: [("Low", 0.6), ("Normal", 1), ("High", 1.6)],
                        selection: $sensitivity
                    )
                }
            }
        }
    }
}

// MARK: - Now playing

private struct PlaylistPanel: View {
    let playlist: PlayerPlaylist
    @ObservedObject var queue: PlayerQueue
    let onPlay: (Int) -> Void
    @Environment(\.closePlayerPanel) private var close

    var body: some View {
        PlayerCard(title: "Now playing", scrolls: false) {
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
            // A list takes all the room it is offered.
            .frame(maxHeight: CGFloat(queue.order.count) * Self.rowHeight)
            .padding(.horizontal, 8)
        }
    }

    private static var rowHeight: CGFloat { 66 }

    private func row(_ item: Int) -> some View {
        let info = playlist.row(item)
        let current = item == queue.index
        return HStack(spacing: 8) {
            // Closes too: the video waits while a card is open.
            Button { onPlay(item); close() } label: {
                HStack(spacing: 12) {
                    PosterThumb(url: info.imageURL, image: info.image, width: 88, height: 50, corner: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title)
                            .font(.subheadline)
                            .foregroundStyle(current ? PanuraTheme.accent : PanuraTheme.onSurface)
                            .lineLimit(2)
                        if let duration = info.duration {
                            Text(duration)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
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
                    PlayerIcon("close", size: 20)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
            }
        }
        .padding(6)
        .frame(height: Self.rowHeight - 4)
        .background(Color.white.opacity(current ? 0.12 : 0), in: GlassShape.control)
    }
}

private enum PanelValue {
    static func delay(_ ms: Int) -> String {
        ms == 0 ? "0 ms" : String(format: "%+d ms", ms)
    }

    static var languages: [(label: String, value: String)] {
        [(label: "None", value: "")] + PlayerLanguages.common.map { (label: $0, value: $0) }
    }
}
