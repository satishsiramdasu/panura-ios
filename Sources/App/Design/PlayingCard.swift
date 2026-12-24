import SwiftUI

/// What is playing where you are not looking, on a card over the floating bar:
///
///     [tv] Title                    (↺10) (▮▮) (■)
///          Living Room TV · 12m left
///     ━━━━━━━━━━━━━━━╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
///
/// Over the bar and not under it, where the banner is: a thumb after Pause
/// should not find an advert. No picture and no scrubber either. The card opens
/// the place that has them.
struct PlayingCard: View {
    let title: String
    let place: String
    let icon: String
    let playing: Bool
    var position: Double = 0
    /// 0 for what has no end to count towards, and nothing to step back to.
    var duration: Double = 0
    var live = false
    let onOpen: () -> Void
    let onPlayPause: () -> Void
    let onStepBack: () -> Void
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(PanuraTheme.accent)
                        .frame(width: 36, height: 36)
                        .background(PanuraTheme.accent.opacity(0.16), in: GlassShape.round(10))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title.isEmpty ? "Playing" : title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PanuraTheme.onSurface)
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Text(place).lineLimit(1)
                            // The place gives way first: how long is left is always whole.
                            if let left { Text("· \(left)").monospacedDigit().fixedSize() }
                        }
                        .font(.caption2)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the controls")
            if !live { button("gobackward.10", "Back 10 seconds", action: onStepBack) }
            Button(action: onPlayPause) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PanuraTheme.onAccent)
                    .frame(width: 40, height: 40)
                    .background(PanuraTheme.accent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
            .accessibilityLabel(playing ? "Pause" : "Play")
            // The video, not the connection: a TV stays linked for the next one.
            button("stop.fill", "Stop playing on \(place)", action: onStop)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: BarMetrics.playingCard)
        .overlay(alignment: .bottomLeading) { if !live, duration > 0 { line } }
        .floatingGlass(GlassShape.round(16))
        .padding(.horizontal, 12)
        .padding(.bottom, BarMetrics.playingSpace - BarMetrics.playingCard)
        .stopsTouches()
    }

    private var line: some View {
        GeometryReader { geo in
            Rectangle().fill(Color.white.opacity(0.12))
            Rectangle().fill(PanuraTheme.accent)
                .frame(width: geo.size.width * min(max(position / duration, 0), 1))
        }
        .frame(height: 2)
        .allowsHitTesting(false)
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var left: String? {
        if live { return "Live" }
        return Self.timeLeft(position: position, duration: duration)
    }

    /// "12m left", or nil when there is no end to count towards.
    static func timeLeft(position: Double, duration: Double) -> String? {
        guard duration > 0 else { return nil }
        let left = max(0, duration - position)
        if left < 30 { return "almost done" }
        // Up, not down: with 50 seconds to go there is a minute left, not none.
        let minutes = Int((left / 60).rounded(.up))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m left" : "\(minutes)m left"
    }
}

/// The card for whatever is playing out of sight. A TV comes before this device:
/// it is in a room with people in it.
struct PlayingCardHost: View {
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var chromecast = CastManager.shared
    @ObservedObject private var playback = PlaybackSession.shared

    /// Something is, so the bars make room for it.
    @MainActor static var isNeeded: Bool {
        PanuraCastManager.shared.isCasting || CastManager.shared.isCasting
            || PlaybackSession.shared.inBackground
    }

    var body: some View {
        if panura.isCasting {
            PlayingCard(
                title: panura.streamTitle,
                place: panura.connectedTVName.isEmpty ? "Your TV" : panura.connectedTVName,
                icon: "tv.fill",
                playing: panura.playback.isPlaying,
                position: Double(panura.playback.positionMs) / 1000,
                duration: Double(panura.playback.durationMs) / 1000,
                live: panura.playback.isLive,
                onOpen: { CastPicker.shared.openControls() },
                onPlayPause: { panura.playback.isPlaying ? panura.pause() : panura.play() },
                onStepBack: { panura.seek(byMs: -10_000) },
                onStop: stopCast
            )
        } else if chromecast.isCasting {
            // It reports only when something changes; the seconds between are ours.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                PlayingCard(
                    title: chromecast.castingTitle ?? "",
                    place: chromecast.connectedDeviceName ?? "Your TV",
                    icon: "tv.fill",
                    playing: chromecast.isRemotePlaying,
                    position: chromecast.livePosition,
                    duration: chromecast.liveDuration,
                    live: false,
                    onOpen: { CastPicker.shared.openControls() },
                    onPlayPause: { chromecast.toggleRemotePlay() },
                    onStepBack: { chromecast.seekRemote(by: -10) },
                    onStop: stopCast
                )
            }
        } else if playback.inBackground {
            if let engine = playback.apple {
                BackgroundPlayingCard(model: engine)
            } else if let engine = playback.vlc {
                BackgroundPlayingCard(model: engine)
            }
        }
    }

    /// Queues the ad for leaving a cast; shown at once here, where there is no
    /// cast page to wait for.
    private func stopCast() {
        CastFlow.shared.stopCasting()
        if !CastPicker.shared.controlsOpen { AdManager.shared.flushQueued() }
    }
}

/// Sound going on with the player closed. Opening it brings the picture back.
private struct BackgroundPlayingCard<Model: PlayerEngine>: View {
    @ObservedObject var model: Model

    var body: some View {
        PlayingCard(
            title: model.displayTitle,
            place: UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone",
            icon: "headphones",
            playing: model.isPlaying,
            position: model.elapsedSeconds,
            duration: model.totalSeconds,
            live: model.totalSeconds <= 0,
            onOpen: { PlaybackSession.shared.restore() },
            onPlayPause: { model.togglePlay() },
            onStepBack: { model.seekExact(seconds: max(0, model.elapsedSeconds - 10)) },
            onStop: { PlaybackSession.shared.stop() }
        )
    }
}
