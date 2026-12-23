import SwiftUI

/// What the player offers once an episode has ended.
struct UpNext: Equatable {
    var show: String
    var episode: ShowEpisode
    /// Goes on by itself after a few seconds; off when Autoplay is.
    var automatic: Bool
}

/// Going on to the next episode without being asked. On until turned off, as
/// on Android.
enum Autoplay {
    static let key = "autoplay_next"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The end of an episode: what comes next, and a few seconds to say otherwise.
///
/// `counting` is false once the list of episodes has been opened: somebody who
/// went looking has not finished choosing, and is not hurried on.
struct EpisodeEndView: View {
    let upNext: UpNext
    let counting: Bool
    let onPlayNext: () -> Void
    let onReplay: () -> Void
    let onAllEpisodes: () -> Void
    let onClose: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var left = 8

    private var automatic: Bool { upNext.automatic && counting }
    private var episode: ShowEpisode { upNext.episode }

    var body: some View {
        GeometryReader { screen in
            let wide = screen.size.width > screen.size.height
            let layout = wide
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 28))
                : AnyLayout(VStackLayout(alignment: .center, spacing: 20))
            layout {
                picture(width: wide ? 232 : 280)
                words(wide: wide)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            // Nothing under this may be touched through it.
            Color.black.opacity(0.92).ignoresSafeArea().contentShape(Rectangle()).onTapGesture {}
        }
        .overlay(alignment: .topLeading) {
            Button(action: onClose) {
                PlayerIcon("close", size: 24).frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel("Close the player")
            .padding(8)
        }
        // Only while it can be seen: a phone put away is not a yes.
        .task(id: automatic && scenePhase == .active) {
            guard automatic, scenePhase == .active else { return }
            while left > 0 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                left -= 1
            }
            onPlayNext()
        }
    }

    @ViewBuilder
    private func picture(width: CGFloat) -> some View {
        if let art = episode.art.flatMap(URL.init(string:)) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: width, height: width * 9 / 16)
                .overlay {
                    RemoteImage(url: art) { phase in
                        if case .success(let image) = phase { image.resizable().scaledToFill() }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private func words(wide: Bool) -> some View {
        VStack(alignment: wide ? .leading : .center, spacing: 4) {
            Text(automatic ? "Next episode in \(left) \(left == 1 ? "second" : "seconds")" : "Next episode")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(PanuraTheme.accent)
            Text([episode.name, episode.place, episode.title].first { !$0.isEmpty } ?? "")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
            Text(details)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(2)
            HStack(spacing: 8) {
                button("Play now", filled: true, action: onPlayNext)
                button("Replay", action: onReplay)
                button("All episodes", action: onAllEpisodes)
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(wide ? .leading : .center)
        .frame(maxWidth: 420, alignment: wide ? .leading : .center)
    }

    private var details: String {
        var parts = [upNext.show]
        if !episode.name.isEmpty { parts.append(episode.place) }
        if let seconds = episode.seconds, seconds > 0 {
            let end = Date().addingTimeInterval(Double(seconds))
            parts.append("Ends at " + end.formatted(date: .omitted, time: .shortened))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " \u{00b7} ")
    }

    private func button(_ title: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(filled ? PanuraTheme.onAccent : Color.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(filled ? PanuraTheme.accent : Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
