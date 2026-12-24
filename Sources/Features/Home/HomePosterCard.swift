import AVFoundation
import SwiftUI

/// A video on Home: its picture, as wide as the picture is, and its name.
struct HomePosterCard: View {
    enum Picture: Hashable {
        /// An address, and another to try where the first is no picture.
        case web(URL, URL?)
        /// A frame the player kept.
        case file(String)
        /// A video in the photo library.
        case library(String)
        /// One from before identifiers were kept: its name, and how long it runs.
        case named(String, seconds: Double)
        /// A video file on this phone.
        case video(URL)
        /// The first of these there is a picture for.
        case first([Picture])
    }

    /// What it is about, to remember how wide its picture turned out.
    let key: String
    let title: String
    let picture: Picture?
    let fallback: String
    /// "12m left", over the picture.
    var chip: String?
    var progress: Double = 0
    var busy = false
    /// The link has gone; what is under it still can be read.
    var expired = false

    private static let height: CGFloat = 104
    /// So a row does not shift as its pictures arrive again.
    @MainActor private static var widths: [String: CGFloat] = [:]

    @State private var image: UIImage?
    @State private var width: CGFloat?

    private var shownWidth: CGFloat { width ?? Self.widths[key] ?? Self.height * 16 / 9 }
    private var narrow: Bool { shownWidth < 110 }

    /// On a tall picture there is room for the number and not for the words.
    private var chipText: String? {
        guard let chip else { return nil }
        guard narrow else { return chip }
        return chip == "Next episode" ? "Next" : chip.replacingOccurrences(of: " left", with: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .frame(width: shownWidth, height: Self.height)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: fallback)
                            .font(.system(size: 26))
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
                .opacity(expired ? 0.45 : 1)
                .overlay { if busy { working } }
                .overlay { if expired { expiredMark } }
                .overlay(alignment: .topTrailing) { if let chipText, !expired { mark(chipText) } }
                .overlay(alignment: .bottomLeading) { if progress > 0 { line } }
                .clipShape(GlassShape.card)
                .glass(GlassShape.card)
            Text(title)
                .font(.caption)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .lineLimit(1)
                .frame(width: shownWidth, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .task(id: picture) { await load() }
    }

    private var working: some View {
        ZStack {
            Color.black.opacity(0.45)
            ProgressView().tint(.white)
        }
    }

    private var expiredMark: some View {
        mark(narrow ? "Expired" : "Link expired").frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mark(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.62), in: GlassShape.round(8))
            .padding(6)
    }

    private var line: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(.white.opacity(0.25))
            Rectangle().fill(PanuraTheme.accent).frame(width: shownWidth * min(max(progress, 0), 1))
        }
        .frame(height: 4)
    }

    private func load() async {
        let size = CGSize(width: Self.height * 16 / 3, height: Self.height * 3)
        guard let found = await picture?.image(size: size), !Task.isCancelled else { return }
        image = found
        guard found.size.height > 0 else { return }
        // From a film poster to a widescreen frame, and no further either way.
        let ratio = min(max(found.size.width / found.size.height, 2 / 3), 16 / 9)
        width = Self.height * ratio
        Self.widths[key] = width
    }
}

extension HomePosterCard.Picture {
    /// For something played: its poster, or a picture of the video itself where it
    /// is on this phone, or the frame the player kept.
    static func played(
        _ item: MediaItem, poster: String?, alternate: String?, frame: String?, seconds: Double
    ) -> Self {
        var pictures = [Self.web(poster, alternate)].compactMap { $0 }
        let kept = frame.map { Self.file($0) }
        if let id = item.photoID {
            pictures.append(.library(id))
        } else if LocalVideosModel.isLibrary(item) {
            pictures.append(.named(item.title, seconds: seconds))
        }
        if let kept { pictures.append(kept) }
        if item.url.isFileURL { pictures.append(.video(item.url)) }
        return .first(pictures)
    }

    func image(size: CGSize) async -> UIImage? {
        switch self {
        case .web(let first, let second):
            if let image = await ImageStore.shared.image(for: first) { return image }
            guard let second else { return nil }
            return await ImageStore.shared.image(for: second)
        case .file(let path):
            let now = ResumeThumbnails.current(path)
            return await Task.detached { UIImage(contentsOfFile: now) }.value
        case .library(let id):
            // Asking for a picture must not bring up the question of access.
            guard LocalVideosModel.mayRead else { return nil }
            return await LocalVideosModel.thumbnail(localIdentifier: id, size: size)
        case .named(let title, let seconds):
            guard LocalVideosModel.mayRead,
                  let id = await LocalVideosModel.identifier(named: title, seconds: seconds)
            else { return nil }
            return await LocalVideosModel.thumbnail(localIdentifier: id, size: size)
        case .video(let url):
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = size
            let time = CMTime(seconds: 1, preferredTimescale: 600)
            return (try? await generator.image(at: time).image).map { UIImage(cgImage: $0) }
        case .first(let pictures):
            for picture in pictures {
                if let image = await picture.image(size: size) { return image }
            }
            return nil
        }
    }

    /// The address of a picture somebody else made, as the lists keep it.
    static func web(_ poster: String?, _ alternate: String?) -> Self? {
        guard let first = poster.flatMap(URL.init(string:)) else {
            return alternate.flatMap(URL.init(string:)).map { .web($0, nil) }
        }
        return .web(first, alternate.flatMap(URL.init(string:)))
    }
}

extension ResumeEntry {
    var picture: HomePosterCard.Picture {
        .played(
            mediaItem, poster: poster, alternate: posterAlt, frame: thumbnailPath, seconds: duration
        )
    }
}

extension WatchedEntry {
    var picture: HomePosterCard.Picture {
        .played(mediaItem, poster: poster, alternate: nil, frame: nil, seconds: 0)
    }
}
