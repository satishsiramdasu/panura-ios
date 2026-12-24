import SwiftUI

/// What Home offers while it has little of somebody's own to show.
struct HomeStart: Equatable {
    /// Our own page with a film anybody may show: it cannot go away or change.
    static let filmPage = "https://panura.app/demo"
    /// With this many videos to carry on with, Home is somebody's own and needs
    /// no help from us.
    private static let enough = 3

    /// The film to try Panura with.
    var film = false
    /// The device's newest videos, or the offer to show them.
    var phone = false
    /// The way to a TV, for somebody who has never used one.
    var tv = false

    init(newcomer: Bool, filmClosed: Bool, toResume: Int, finishedAny: Bool, everCast: Bool) {
        let played = toResume > 0 || finishedAny
        let room = toResume < Self.enough
        film = newcomer && !played && !filmClosed
        phone = room
        tv = room && !everCast
    }
}

/// Panura in one press: a page, the video found on it, and where to play it.
struct FilmCard: View {
    let onTry: () -> Void
    let onClose: () -> Void

    var body: some View {
        Button(action: onTry) {
            // The picture is as big as the card allows, never the other way round.
            Color.clear
                .overlay { Image("HomeFilm").resizable().scaledToFill() }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.05), location: 0.25),
                            .init(color: .black.opacity(0.88), location: 0.80),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .overlay(alignment: .bottom) { words }
                .frame(height: 214)
                .clipShape(GlassShape.round(18))
                .glass(GlassShape.round(18))
                .contentShape(GlassShape.round(18))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.55), in: Circle())
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hide")
        }
    }

    private var words: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Try it with a short film").font(.headline)
                Text("Panura finds the video on the page. Play it here or on your TV.")
                    .font(.caption)
                    .opacity(0.85)
                // The licence asks for the credit wherever the picture is shown.
                Text("Big Buck Bunny, Blender Foundation, CC BY 3.0")
                    .font(.system(size: 9.5))
                    .opacity(0.55)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Try it")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(PanuraTheme.onAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(PanuraTheme.accent, in: Capsule())
        }
        .padding(.leading, 16)
        .padding([.trailing, .bottom], 14)
    }
}

/// One line that says what it does, pressed anywhere. `action` is its button's
/// word; without one it leads on.
struct StartRow: View {
    let icon: String
    let title: String
    let note: String
    var action: String?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(PanuraTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(PanuraTheme.accent.opacity(0.12), in: GlassShape.round(11))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .lineLimit(1)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let action {
                    Text(action)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .glass(Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 64)
            .glass(GlassShape.round(16))
            .contentShape(GlassShape.round(16))
        }
        .buttonStyle(.plain)
    }
}
