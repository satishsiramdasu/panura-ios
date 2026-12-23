import Foundation

/// Telling the film from what stands next to it. Android's `FoundVideos.kt`.
extension Array where Element == ExtractedVideo {
    /// The videos in this list that look like an advert, a trailer or a hover
    /// preview. Only ever by comparison: a trailer alone on its page is what
    /// somebody came for.
    func extras() -> Set<ExtractedVideo.ID> {
        guard count > 1 else { return [] }
        let longest = compactMap { $0.probeResult?.seconds }.max() ?? 0
        let found = filter { video in
            if let seconds = video.probeResult?.seconds {
                if seconds < 180, seconds * 4 < longest { return true }
                // Nobody makes a ten-minute advert, whatever its address says.
                if seconds > 600 { return false }
            }
            return video.saysExtra
        }
        return found.count == count ? [] : Set(found.map(\.id))
    }

    /// Everything where it was in `order`, and what is new after it.
    func keeping(_ order: [ExtractedVideo.ID]) -> [ExtractedVideo] {
        func place(_ video: ExtractedVideo) -> Int { order.firstIndex(of: video.id) ?? order.count }
        return enumerated().sorted { a, b in
            let (pa, pb) = (place(a.element), place(b.element))
            return pa == pb ? a.offset < b.offset : pa < pb
        }.map(\.element)
    }
}

extension ExtractedVideo {
    /// Words a site puts in the address of something that is not the film itself.
    private static let extraWords = try? NSRegularExpression(
        pattern: #"(?:^|[^a-z])(?:ads?|adserver|advert\w*|pre-?roll|mid-?roll|vast|promo|preview|trailer|teaser|bumper|sponsor\w*)(?:[^a-z]|$)"#
    )

    fileprivate var saysExtra: Bool {
        let address = url.absoluteString.lowercased().components(separatedBy: "?").first ?? ""
        return Self.extraWords?.firstMatch(in: address, range: NSRange(address.startIndex..., in: address)) != nil
    }

    var isHLS: Bool {
        if probeResult?.hlsType != nil { return true }
        if ["hls", "m3u8"].contains((contentType ?? "").lowercased()) { return true }
        return url.absoluteString.lowercased().contains(".m3u8")
    }
}
