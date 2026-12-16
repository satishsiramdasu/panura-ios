import Foundation

/// Bitmap subtitles (PGS, VobSub) offered beside an HLS stream.
///
/// HLS can only carry text subtitles, so the backend extracts image tracks as
/// sidecar files next to `master.m3u8` and names each in the served master as
/// a comment that AVPlayer and VLC both skip:
///
///     #OTT-SUB-IMG:LANGUAGE="en",CODEC="pgs",URI="https://cdn/dir/sub_en.sup"
///
/// The page's script never sees that body - the players fetch the master
/// natively, out of reach of the network hooks - so the app reads it itself
/// when a playlist is detected. Only VLC can draw these: a track found here
/// makes Auto open VLC (`PlayerEngine.needsVLC`).
enum ImageSubtitles {
    static let tag = "#OTT-SUB-IMG:"

    /// The codec a sidecar's extension implies, or nil for anything that is not
    /// an image subtitle. `.sub` is left out on purpose: alone it is unplayable
    /// VobSub data or a MicroDVD text file, and VLC finds the VobSub one itself
    /// from the `.idx` beside it.
    static func codec(for url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "sup": return "pgs"
        case "idx": return "vobsub"
        default: return nil
        }
    }

    /// Every `#OTT-SUB-IMG` line in a master playlist, as tracks. A relative
    /// URI is read against the master's own URL.
    static func parse(_ text: String, base: URL) -> [SubtitleTrack] {
        var tracks: [SubtitleTrack] = []
        var seen = Set<String>()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(tag),
                  let uri = HLSExtras.attribute("URI", in: line), !uri.isEmpty,
                  let url = URL(string: uri, relativeTo: base)?.absoluteURL,
                  seen.insert(url.absoluteString).inserted
            else { continue }
            let language = HLSExtras.attribute("LANGUAGE", in: line) ?? ""
            let declared = HLSExtras.attribute("CODEC", in: line)?.lowercased() ?? ""
            let format = declared.isEmpty ? Self.codec(for: url) : declared
            tracks.append(SubtitleTrack(
                url: url,
                label: label(language: language, codec: format),
                language: language,
                isImage: true,
                codec: format
            ))
        }
        return tracks
    }

    /// Fetches a detected playlist and returns the image tracks its master
    /// names. Empty for a media playlist, a non-playlist, or any failure - the
    /// stream still plays, just without these.
    static func fetch(_ url: URL, headers: [String: String]) async -> [SubtitleTrack] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              // A master is a few kilobytes; anything far larger is a media
              // playlist or not a playlist at all.
              data.count < 512 * 1024,
              let text = String(data: data, encoding: .utf8),
              text.hasPrefix("#EXTM3U"),
              text.contains(tag)
        else { return [] }
        return parse(text, base: url)
    }

    /// "English · PGS", or the bare language or format when one is missing.
    static func label(language: String, codec: String?) -> String {
        let name = language.isEmpty
            ? ""
            : (Locale.current.localizedString(forLanguageCode: language) ?? language.uppercased())
        var format = ""
        switch codec {
        case "pgs", "hdmv_pgs_subtitle": format = "PGS"
        case "vobsub", "dvd_subtitle", "dvdsub": format = "VobSub"
        case let other?: format = other.uppercased()
        case nil: break
        }
        return [name, format].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
