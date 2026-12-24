import SwiftUI

/// What a master playlist offers to save, and the sheet that asks.
///
/// Ported from Android's `HlsTrackParser` and `HlsSaveSheetContent`: a title
/// field, then Quality, Audio and Subtitles as rows of pills. Quality carries
/// the size worked out from the rung's average bandwidth and the running time,
/// the same figure the found-video sheet quotes.
struct SaveOptions: Identifiable {
    struct Variant: Hashable {
        let url: URL
        /// "1080p", or "" when the rung does not say.
        let resolution: String
        let bps: Double
        /// The rung names an audio group, so its audio is a playlist of its own.
        let hasAudioGroup: Bool
    }
    struct Track: Hashable {
        let url: URL
        let name: String
        let language: String

        var label: String { language.isEmpty ? name : "\(name) (\(language))" }
    }

    let id = UUID()
    let video: ExtractedVideo
    var title: String
    var variants: [Variant]
    var audio: [Track]
    var subtitles: [Track]
    var seconds: Double

    /// A single rung with nothing to choose from is saved without asking.
    var needsSheet: Bool { variants.count > 1 || !audio.isEmpty || !subtitles.isEmpty }

    func sizeLabel(_ variant: Variant) -> String? {
        guard seconds > 0, variant.bps > 0 else { return nil }
        return "~" + StreamProbe.formatSize(Int64(variant.bps * seconds / 8))
    }

    static func parse(master: String, base: URL, video: ExtractedVideo, title: String, seconds: Double) -> SaveOptions {
        var variants: [Variant] = []
        var audio: [Track] = []
        var subtitles: [Track] = []
        var pending: (res: String, bps: Double, group: Bool)?

        for raw in master.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper.hasPrefix("#EXT-X-STREAM-INF") {
                let res = line.range(of: #"RESOLUTION=\d+x(\d+)"#, options: [.regularExpression, .caseInsensitive])
                    .flatMap { String(line[$0]).split(separator: "x").last }
                    .map { "\($0)p" } ?? ""
                let bps = number("AVERAGE-BANDWIDTH", in: line) ?? number("BANDWIDTH", in: line) ?? 0
                pending = (res, bps, upper.contains("AUDIO=\""))
            } else if let p = pending, !line.isEmpty, !line.hasPrefix("#") {
                if let url = URL(string: line, relativeTo: base)?.absoluteURL {
                    variants.append(Variant(url: url, resolution: p.res, bps: p.bps, hasAudioGroup: p.group))
                }
                pending = nil
            } else if upper.hasPrefix("#EXT-X-MEDIA") {
                guard let name = quoted("NAME", in: line),
                      let uri = quoted("URI", in: line),
                      let url = URL(string: uri, relativeTo: base)?.absoluteURL else { continue }
                let track = Track(url: url, name: name, language: quoted("LANGUAGE", in: line) ?? "")
                if upper.contains("TYPE=AUDIO"), !audio.contains(where: { $0.url == url }) {
                    audio.append(track)
                } else if upper.contains("TYPE=SUBTITLES"), !subtitles.contains(where: { $0.url == url }) {
                    subtitles.append(track)
                }
            }
        }
        variants.sort { $0.bps > $1.bps }
        return SaveOptions(
            video: video, title: title, variants: variants, audio: audio,
            subtitles: subtitles, seconds: seconds
        )
    }

    private static func quoted(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: name + "=\"", options: .caseInsensitive) else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func number(_ name: String, in line: String) -> Double? {
        let pattern = "(?<![-A-Z])" + name + "=(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line)
        else { return nil }
        return Double(line[range])
    }
}

/// Which quality, language and subtitles to keep. Hands back their indexes; a
/// subtitle index of nil is "None".
struct SaveOfflinePanel: View {
    @Environment(\.closePanel) private var close
    let options: SaveOptions
    let onConfirm: (_ title: String, _ variant: Int, _ audio: Int?, _ subtitle: Int?) -> Void

    @State private var title: String
    @State private var variant = 0
    @State private var audio = 0
    @State private var subtitle: Int?

    init(options: SaveOptions, onConfirm: @escaping (String, Int, Int?, Int?) -> Void) {
        self.options = options
        self.onConfirm = onConfirm
        _title = State(initialValue: options.title)
    }

    var body: some View {
        FloatingPanel(title: "Save for offline") {
            PanelField(label: "Name", text: $title, prompt: options.title)
            section("Quality") {
                ForEach(options.variants.indices, id: \.self) { i in
                    let v = options.variants[i]
                    let name = v.resolution.isEmpty ? "\(Int(v.bps / 1000)) kbps" : v.resolution
                    GlassChip(
                        label: options.sizeLabel(v).map { "\(name) (\($0))" } ?? name, selected: variant == i
                    ) { variant = i }
                }
            }
            if !options.audio.isEmpty {
                section("Audio") {
                    ForEach(options.audio.indices, id: \.self) { i in
                        GlassChip(label: options.audio[i].label, selected: audio == i) { audio = i }
                    }
                }
            }
            if !options.subtitles.isEmpty {
                section("Subtitles") {
                    GlassChip(label: "None", selected: subtitle == nil) { subtitle = nil }
                    ForEach(options.subtitles.indices, id: \.self) { i in
                        GlassChip(label: options.subtitles[i].label, selected: subtitle == i) { subtitle = i }
                    }
                }
            }
            PanelButton(text: "Save", icon: "arrow.down.to.line") {
                close { onConfirm(title, variant, options.audio.isEmpty ? nil : audio, subtitle) }
            }
            .padding(.top, 6)
        }
    }

    private func section<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .padding(.leading, 4)
            FlowLayout(spacing: 8) { content() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }
}
