import SwiftUI

/// The one screen for "what is happening with the TV".
///
/// It covers the whole arc — reading the file, converting it, handing it over,
/// and then playing — because those are one event to the person watching, even
/// though they are three unrelated mechanisms in the code. Before this, the
/// first three were invisible and only the last had a screen, so a Dolby Vision
/// clip looked like a phone that had stopped responding.
///
/// Once the video is on the TV this steps out of the way and shows the controls
/// for whichever receiver has it. The two are not interchangeable: Panura's own
/// receiver reports position, tracks and volume, and a Chromecast reports far
/// less, so pretending they are the same screen would mean showing dead
/// controls on one of them.
struct CastSessionView: View {
    @ObservedObject private var flow = CastFlow.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared
    @Environment(\.castPageClose) private var close

    var body: some View {
        Group {
            switch flow.stage {
            case .idle, .playing:
                controls
            case let .reading(title):
                busy(
                    title: title,
                    caption: "Getting the video ready",
                    detail: "Reading it out of your library. A video still in iCloud is fetched first.",
                    progress: nil
                )
            case let .converting(title, explanation, progress, overridable):
                busy(
                    title: title, caption: "Preparing for the TV",
                    detail: explanation, progress: progress, overridable: overridable
                )
            case let .offerConversion(title, explanation, overridable):
                conversionOffer(title: title, explanation: explanation, overridable: overridable)
            case let .choosingAudio(title, options):
                audioQuestion(title: title, options: options)
            case let .sending(title, device):
                busy(
                    title: title,
                    caption: "Sending to \(device)",
                    detail: "The video is served from this phone, so keep it on the network and awake.",
                    progress: nil
                )
            case let .failed(message):
                failure(message)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .swipesBack(close)
        .holdsTouches()
        .pageBackdrop()
        // No banner of its own: this page is a layer inside the shell, above
        // everything but the shell's bottom edge, so the app's one banner stays
        // where it is underneath. See `RootTabView.shell`.
        .accessibilityAddTraits(.isModal)
    }

    /// Whichever receiver has the video. Nothing playing anywhere falls through
    /// to the picker, since the screen was opened to reach a TV.
    @ViewBuilder
    private var controls: some View {
        if panura.isCasting {
            PanuraCastControlView()
        } else if chromecast.isCasting {
            ChromecastControlView()
        } else if !flow.queue.isEmpty {
            CastQueueView()
        } else {
            CastStep(icon: "tv", title: "Nothing is on a TV") {
                PanelButton(text: "Choose a TV", icon: "tv") {
                    close()
                    CastPicker.shared.open()
                }
                PanelAction(text: "Close", icon: "xmark", action: close)
            }
        }
    }

    /// The waiting states differ only in what they can honestly say. A bar that
    /// fills appears only where there is a real number behind it.
    private func busy(
        title: String, caption: String, detail: String,
        progress: Float?, overridable: Bool = false
    ) -> some View {
        CastStep(icon: "tv.fill", title: caption, name: title, detail: detail) {
            Group {
                if let progress {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(progress))
                        Text("\(Int(progress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                } else {
                    ProgressView()
                }
            }
            .tint(PanuraTheme.accent)
            .padding(.bottom, 10)
            // Only where the conversion is a judgement about this TV, not a
            // limit of the receiver.
            if overridable {
                PanelAction(text: "Send original", icon: "paperplane") { flow.sendOriginal() }
            }
            PanelAction(text: "Cancel", icon: "xmark") { flow.cancel() }
        }
    }

    /// The conversion, offered. When one is due it says that an ad comes with
    /// it: a rewarded ad's reward has to be named before the ad.
    private func conversionOffer(title: String, explanation: String, overridable: Bool) -> some View {
        CastStep(
            icon: "wand.and.stars", title: "This video needs converting for the TV", name: title,
            detail: explanation
        ) {
            PanelButton(text: "Convert and play on TV", icon: "play.tv") { flow.answerConversion(.convert) }
            if FeatureFlags.adsEnabled, AdPolicy.allows(.conversion) {
                Text("A short ad plays while it converts.")
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            if overridable {
                PanelAction(text: "Send original", icon: "paperplane") { flow.answerConversion(.original) }
            }
            PanelAction(text: "Cancel", icon: "xmark") { flow.answerConversion(.cancel) }
        }
    }

    /// Which language to send. Asked once, before anything is prepared.
    private func audioQuestion(title: String, options: [CastLocalMedia.AudioOption]) -> some View {
        CastStep(
            icon: "waveform", title: "Which language?", name: title,
            detail: "This screen plays one language at a time. Surround tracks are sent as stereo."
        ) {
            ForEach(options) { option in
                PanelAction(text: option.label, icon: "speaker.wave.2") { flow.pickAudio(option) }
            }
            PanelAction(text: "Cancel", icon: "xmark") { flow.cancel() }
        }
    }

    private func failure(_ message: String) -> some View {
        CastStep(icon: "exclamationmark.triangle", title: "That did not play", detail: message) {
            PanelButton(text: "Close") {
                flow.cancel()
                close()
            }
        }
    }
}

/// One moment on the way to the TV: what is happening, to what, and what can be
/// done about it.
private struct CastStep<Actions: View>: View {
    let icon: String
    let title: String
    var name: String?
    var detail: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(PanuraTheme.accent)
                        .frame(width: 80, height: 80)
                        .glass(GlassShape.round(24))
                        .padding(.bottom, 8)
                    Text(title).font(.headline)
                    if let name {
                        Text(name)
                            .font(.subheadline)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .lineLimit(2)
                    }
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(spacing: 8) { actions }.padding(.top, 14)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: page.size.height)
            }
        }
    }
}

/// What a Chromecast can actually be asked.
///
/// Far less than Panura's own receiver, and the screen says only what is true:
/// the SDK reports whether it is playing and how much is left, and takes
/// play/pause and stop. No scrubber, because a position this screen cannot
/// trust would be a slider that fights the TV.
struct ChromecastControlView: View {
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var flow = CastFlow.shared
    @Environment(\.castPageClose) private var close

    var body: some View {
        VStack(spacing: 0) {
            CastControlBar(
                device: cast.connectedDeviceName ?? "Chromecast",
                note: cast.remoteTimeLeft.isEmpty ? nil : cast.remoteTimeLeft,
                onDone: close
            )

            ScrollView {
                VStack(spacing: 26) {
                    CastHero(
                        title: cast.castingTitle ?? "Video",
                        posterURL: CastFlow.shared.nowPlaying?.posterURL,
                        posterImage: CastFlow.shared.nowPlaying?.posterImage
                    )

                    // The one control the receiver answers for. No scrubber and
                    // no skips: a position this screen cannot trust would be a
                    // slider that fights the TV.
                    CastPlayButton(playing: cast.isRemotePlaying) { cast.toggleRemotePlay() }

                    castError

                    muxUnavailableNote

                    LiveConversionNote()

                    HStack(spacing: 10) {
                        audioPicker
                        subtitlePicker
                    }

                    if flow.tracks.count > 1 {
                        Text("Changing audio restarts the video on the TV from where it is now.")
                            .font(.caption2)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .multilineTextAlignment(.center)
                    }

                    PhoneRelayNotice()

                    Text("This television is a Chromecast, so play and pause are all it reports back.")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }

            CastQueueInline()

            CastStopButton(title: "Stop casting") {
                cast.stopRemote()
                close()
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }

    /// What the receiver said when it refused.
    ///
    /// On screen rather than in a log, because the television is the only part
    /// of this that knows anything and a phone with no console attached is
    /// where these get reported from. The Cast error code is the useful half —
    /// 3116403 is a manifest the server refused, 3115xxx is media that could
    /// not be played — so it is printed as given rather than softened into
    /// "something went wrong".
    @ViewBuilder
    private var castError: some View {
        if let message = cast.lastCastError ?? (cast.slowToStart
            ? "The TV is taking a long time to start this. Chromecast TVs sometimes get stuck; if nothing happens, stop casting, restart the TV and try again."
            : nil) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(PanuraTheme.error)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .glassCard()
            .textSelection(.enabled)
        }
    }

    /// Combining video and audio on the phone is not a choice: a stream whose
    /// audio arrives separately does not play on these televisions otherwise.
    /// So there is no switch, only a word when it could not be done.
    @ViewBuilder
    private var muxUnavailableNote: some View {
        if flow.muxUnavailable {
            Text("This video's audio and video could not be combined on the phone (a live channel, encrypted, or a format this cannot open), so it was sent as it is.")
                .font(.caption)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .glassCard()
        }
    }

    /// Which audio is on the television, and how to change it.
    ///
    /// **Only for a stream that had more than one to begin with.** A
    /// Chromecast cannot play alternate audio, so whatever the phone built for
    /// it carries exactly one track — whether that was a filtered master or a
    /// muxed stream. The receiver therefore has no track list to report, and
    /// this is the only place the choice exists at all; it is read from what
    /// the phone built, not from anything the television says.
    ///
    /// Absent entirely for a single-audio stream, which is most of them. A row
    /// reading "Audio: Default" with one option under it teaches people to
    /// stop reading this part of the screen.
    @ViewBuilder
    private var subtitlePicker: some View {
        if !cast.remoteSubtitles.isEmpty {
            Menu {
                Button {
                    cast.selectSubtitle(nil)
                } label: {
                    Label("Off", systemImage: cast.activeSubtitle == nil ? "checkmark" : "")
                }
                ForEach(cast.remoteSubtitles) { sub in
                    Button {
                        cast.selectSubtitle(sub.id)
                    } label: {
                        Label(sub.name, systemImage: cast.activeSubtitle == sub.id ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 13, weight: .semibold))
                    Text(cast.remoteSubtitles.first { $0.id == cast.activeSubtitle }?.name ?? "Subtitles off")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(PanuraTheme.accent)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .buttonGlass(Capsule())
                .contentShape(Capsule())
            }
            .accessibilityLabel("Subtitles")
        }
    }

    @ViewBuilder
    private var audioPicker: some View {
        if flow.tracks.count > 1 {
            VStack(spacing: 6) {
                Menu {
                    ForEach(flow.tracks) { track in
                        Button {
                            flow.changeAudio(to: track.id)
                        } label: {
                            Label(
                                track.label,
                                systemImage: track.id == flow.chosenTrack ? "checkmark" : ""
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                        Text(flow.tracks.first { $0.id == flow.chosenTrack }?.label ?? "Audio")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(PanuraTheme.accent)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .buttonGlass(Capsule())
                    .contentShape(Capsule())
                }

            }
            .accessibilityLabel("Audio track")
        }
    }
}

/// What is lined up for a TV that is not playing anything yet.
struct CastQueueView: View {
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @Environment(\.castPageClose) private var close

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Lined up for the TV")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: close) { HeaderGlyph(icon: "xmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            CastQueueInline(fills: true)
            Group {
                if cast.isConnected || panura.isTVConnected {
                    PanelButton(text: "Play queue", icon: "play.fill") { CastFlow.shared.advance() }
                } else {
                    PanelButton(text: "Choose a TV", icon: "tv") {
                        close()
                        CastPicker.shared.open()
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }
}

private struct CastPageCloseKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// Set by the shell on the cast page it draws as a layer.
    var castPageClose: () -> Void {
        get { self[CastPageCloseKey.self] }
        set { self[CastPageCloseKey.self] = newValue }
    }
}

/// Said while a picture is changed for this screen, with the way out of it:
/// some televisions show the original correctly, and only the person watching
/// can tell.
struct LiveConversionNote: View {
    @ObservedObject private var flow = CastFlow.shared

    var body: some View {
        if let live = flow.live {
            VStack(spacing: 10) {
                Text(live.note)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if live.original {
                    PanelAction(text: "Send original", icon: "paperplane") { flow.sendOriginal() }
                }
            }
        }
    }
}

/// Says so when the television is getting the video through this phone.
///
/// In that case the cast lasts exactly as long as the phone keeps serving it.
/// Leave the app and iOS suspends it within seconds, the TV's next request goes
/// unanswered, and the film stops with nothing on either screen to say why.
/// Auto-lock is held off for as long as this applies — see `RootTabView`.
struct PhoneRelayNotice: View {
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared

    private var reason: String? { Self.reason(panura: panura, chromecast: chromecast) }

    @MainActor
    static func reason(panura: PanuraCastManager, chromecast: CastManager) -> String? {
        if panura.isCasting, panura.mode == "proxy" {
            if panura.target == .web, !panura.castID.hasPrefix("file:") {
                return "A web browser gets every video through your phone."
            }
            return panura.castID.hasPrefix("file:")
                ? PhoneRelay.file.reason
                : "This video can't be opened by the TV directly, so it is passing through your phone."
        }
        if chromecast.isCasting, let relay = panura.chromecastRelay {
            return relay.reason
        }
        return nil
    }

    var body: some View {
        if let reason {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PanuraTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Playing through this phone")
                        .font(.subheadline.weight(.semibold))
                    Text(reason + " Keep Panura open and on the same Wi-Fi until it finishes.")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .glassCard()
        }
    }
}
