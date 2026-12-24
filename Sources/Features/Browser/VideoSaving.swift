import SwiftUI

/// Saves a found video for offline. A plain file, or a stream with nothing to
/// choose from, starts at once; one with several qualities, languages or
/// subtitles puts `options` up first.
@MainActor
final class VideoSaving: ObservableObject {
    @Published var options: SaveOptions?

    private var model: BrowserModel?
    private var onSaved: () -> Void = {}

    /// `onSaved` runs once it has started and the ad after it is over.
    func ask(_ video: ExtractedVideo, from model: BrowserModel, onSaved: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        guard video.isHLS else { save(video, url: video.url); return }
        let item = model.playable(video)
        let title = video.fixedTitle ?? (model.pageTitle.isEmpty ? video.fileLabel : model.pageTitle)
        Task {
            guard let (status, text) = await Self.fetchText(video.url, headers: item.headers),
                  (200..<300).contains(status), text.contains("#EXT-X-STREAM-INF")
            else { save(video, url: video.url); return }
            // The running time only feeds the size shown on each quality, so it
            // is fetched only when there is something to show it on.
            var seconds = 0.0
            if let top = StreamProbe.variants(in: text, base: video.url).max(by: { $0.bps < $1.bps }),
               let (_, media) = await Self.fetchText(top.url, headers: item.headers) {
                seconds = StreamProbe.playlistSeconds(media) ?? 0
            }
            let options = SaveOptions.parse(
                master: text, base: video.url, video: video, title: title, seconds: seconds
            )
            guard !options.variants.isEmpty else { save(video, url: video.url); return }
            if options.needsSheet {
                self.options = options
            } else {
                save(video, url: options.variants[0].url, resolution: options.variants[0].resolution)
            }
        }
    }

    func confirm(_ options: SaveOptions, title: String, variant: Int, audio: Int?, subtitle: Int?) {
        let chosen = options.variants[variant]
        save(
            options.video, url: chosen.url, title: title,
            resolution: chosen.resolution.isEmpty ? nil : chosen.resolution,
            // Audio only counts when the rung keeps it in a playlist of its own.
            audio: chosen.hasAudioGroup ? audio.map { options.audio[$0] } : nil,
            subtitle: subtitle.map { options.subtitles[$0] }
        )
    }

    private func save(
        _ video: ExtractedVideo, url: URL, title: String? = nil, resolution: String? = nil,
        audio: SaveOptions.Track? = nil, subtitle: SaveOptions.Track? = nil
    ) {
        guard let model else { return }
        let item = model.playable(video)
        let typed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        DownloadStore.shared.enqueue(
            title: typed.isEmpty
                ? (video.fixedTitle ?? (model.pageTitle.isEmpty ? video.fileLabel : model.pageTitle))
                : typed,
            pageURL: model.currentURL?.absoluteString ?? video.url.absoluteString,
            streamURL: url,
            headers: item.headers,
            poster: model.posterURL?.absoluteString,
            posterAlt: model.posterFallbackURL?.absoluteString,
            isHLS: video.isHLS,
            resolution: resolution,
            audio: audio,
            subtitle: subtitle
        )
        // After it was enqueued, never before (docs/ads.md §1), and not while
        // the options are still leaving: an ad presented from something that is
        // being dismissed goes with it.
        let done = onSaved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            AdManager.shared.showInterstitial(.download, then: done)
        }
    }

    private static func fetchText(_ url: URL, headers: [String: String]) async -> (Int, String)? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        for (name, value) in headers where !value.isEmpty { request.setValue(value, forHTTPHeaderField: name) }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, String(decoding: data.prefix(2_000_000), as: UTF8.self))
    }
}

extension View {
    /// What to save of a video, over the sheet it was asked for from.
    func saveOptionsPanel(_ saving: VideoSaving) -> some View {
        modifier(SaveOptionsPresenter(saving: saving))
    }
}

private struct SaveOptionsPresenter: ViewModifier {
    @ObservedObject var saving: VideoSaving

    func body(content: Content) -> some View {
        content.floatingPanel(item: $saving.options) { options in
            SaveOfflinePanel(options: options) { title, variant, audio, subtitle in
                saving.confirm(options, title: title, variant: variant, audio: audio, subtitle: subtitle)
            }
        }
    }
}
