import SwiftUI

struct VideoCell: View {
    let item: LocalVideoAsset
    let title: String
    var selected = false
    var selecting = false
    /// The one played most recently, marked with a stripe under the thumbnail —
    /// Android marks it with an accent edge for the same reason: in a library of
    /// near-identical thumbnails, "where was I" is the hardest question.
    var lastPlayed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Thumbnail(item: item, dimmed: selected)
                // A tap selects now, and does not play.
                if !selecting {
                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // How long it is, where a thumbnail always carries it.
                DurationBadge(text: item.durationLabel).padding(5)

                if selecting {
                    SelectionMark(selected: selected)
                        .padding(7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(height: 100)
            .clipShape(GlassShape.card)
            .overlay {
                if selected { GlassShape.card.strokeBorder(PanuraTheme.accent, lineWidth: 3) }
            }
            HStack(spacing: 5) {
                if lastPlayed {
                    Capsule()
                        .fill(PanuraTheme.accent)
                        .frame(width: 3, height: 12)
                }
                Text(title).font(.caption).lineLimit(1)
            }
        }
    }
}

/// The poster frame, bounded.
///
/// The image is an `overlay` on the fill rather than a sibling in a `ZStack`,
/// and that is the whole point. `scaledToFill` reports a *layout* size larger
/// than the box in one axis, so as a ZStack sibling it grew the stack itself —
/// and `.bottomTrailing` then placed the duration badge at the bottom-right of
/// the overflowing image, outside the rounded clip. Hence a badge that appeared
/// on some videos and not others: it survived only when the clip's aspect
/// happened to be close to the video's. An overlay takes the fill's size, so
/// the stack stays the size of the box and the badge lands where it is aimed.
private struct Thumbnail: View {
    let item: LocalVideoAsset
    /// Selected: a bright frame drowned the border and the mark that say so.
    var dimmed = false

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .overlay {
                if let thumb = item.thumbnail {
                    Image(uiImage: thumb).resizable().scaledToFill()
                }
            }
            .overlay { Color.black.opacity(dimmed ? 0.6 : 0) }
            .clipped()
    }
}

/// Whether a video is picked. On a ground of its own, so it reads over any frame.
private struct SelectionMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(PanuraTheme.onAccent)
            .opacity(selected ? 1 : 0)
            .frame(width: 24, height: 24)
            .background(selected ? PanuraTheme.accent : Color.black.opacity(0.45), in: Circle())
            .overlay { Circle().strokeBorder(selected ? PanuraTheme.accent : .white, lineWidth: 2) }
    }
}

/// How long the video runs. White on a scrim rather than on the frame itself,
/// because a poster frame can be any colour and a bright one swallowed it.
private struct DurationBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The list shape: a wide thumbnail, then the name and what is known about the
/// file, for which a grid's caption has no room.
struct VideoRow: View {
    let item: LocalVideoAsset
    let title: String
    /// Filled in once the library has been asked; nil until then, and the chip
    /// simply is not there rather than showing a placeholder that jumps.
    var size: String?
    var selected = false
    var selecting = false
    var lastPlayed = false

    /// The facts worth scanning a list by, in the order they answer questions:
    /// how long, when, how good, how big. Whatever the library has not answered
    /// yet is simply absent — no placeholder that shifts the line when it
    /// arrives.
    private var metaLine: String {
        var parts = [item.durationLabel]
        if let created = item.createdLabel { parts.append(created) }
        if let quality = item.qualityLabel { parts.append(quality) }
        if let size { parts.append(size) }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        HStack(spacing: 10) {
            if selecting {
                SelectionMark(selected: selected)
            }

            ZStack(alignment: .bottomTrailing) {
                Thumbnail(item: item, dimmed: selected)
                DurationBadge(text: item.durationLabel).padding(4)
            }
            // Wider than Android's 120, and 16:9 rather than a guess — a list
            // row is mostly empty next to the name, and the honest thing to put
            // in that space is more of the video.
            .frame(width: 142, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                // One line, dot-separated, spanning the row rather than a
                // cluster of pills hugging the left edge with half the width
                // left over. Duration leads it: the badge sits on the frame,
                // but sorting a library by length means reading it in text.
                Text(metaLine)
                    .font(.caption2)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(8)
        .padding(.leading, 4)
        .glassCard(selected: selected)
        .overlay {
            if selected { GlassShape.card.strokeBorder(PanuraTheme.accent, lineWidth: 2) }
        }
        // The accent edge marking "where was I" rides *on* the row rather than
        // sitting inside the stack. As a first child it pushed the thumbnail
        // across, so the one marked row was the one row out of alignment with
        // the rest of the list.
        .overlay(alignment: .leading) {
            if lastPlayed {
                Capsule()
                    .fill(PanuraTheme.accent)
                    .frame(width: 3)
                    .padding(.vertical, 12)
                    .padding(.leading, 3)
            }
        }
    }
}
