import SwiftUI

// The small pieces the player's controls are made of: Android's own icons at
// Android's own sizes, the scrolling title, and the list the player walks.

/// One of the player's icons, by its Android name.
///
/// The artwork is Android's vector drawables, converted path for path into
/// `Assets.xcassets/Player`, so a button is the same drawing on both phones and
/// not the nearest SF Symbol to it.
struct PlayerIcon: View {
    let name: String
    var size: CGFloat = 24

    init(_ name: String, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("player_" + name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

/// Android's measurements, in points for dp.
enum PlayerMetrics {
    static let icon: CGFloat = 24
    /// Widths tried for the buttons along the bottom, widest first. 40 is
    /// Android's; the rest are for a live stream on a narrow phone, where the
    /// LIVE pill joins the row. The height stays 40, so the target does too.
    static let buttonWidths: [CGFloat] = [40, 36, 32, 28]
    static let button: CGFloat = 40
    static let edge: CGFloat = 8
    static let pill = Color.black.opacity(0.3)
}

private struct PlayerButtonWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = PlayerMetrics.button
}

extension EnvironmentValues {
    var playerButtonWidth: CGFloat {
        get { self[PlayerButtonWidthKey.self] }
        set { self[PlayerButtonWidthKey.self] = newValue }
    }
}

/// An icon at the size of a button: the label of every control in a pill.
struct PlayerGlyph: View {
    let name: String
    @Environment(\.playerButtonWidth) private var width

    init(_ name: String) { self.name = name }

    var body: some View {
        PlayerIcon(name, size: PlayerMetrics.icon)
            .frame(width: width, height: PlayerMetrics.button)
            .contentShape(Rectangle())
    }
}

/// Glass over a moving picture: dark underneath, so a white icon reads on a white
/// scene, and lit from above, so the button is still there on a black one. One
/// dark ground in the flat look.
///
/// Drawn, on iOS 26 too. Apple's glass is only as light as what is behind it, and
/// behind these is the black beside a film: they came out as black discs.
private struct VideoGlass<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    let shape: S

    init(shape: S) { self.shape = shape }

    @ViewBuilder
    func body(content: Content) -> some View {
        if look.flat {
            content.background(PlayerMetrics.pill, in: shape)
        } else {
            content.background {
                shape.fill(Color.black.opacity(0.40))
                shape.fill(LinearGradient(
                    colors: [.white.opacity(0.22), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom
                ))
                shape.strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.42), .white.opacity(0.10)], startPoint: .top, endPoint: .bottom
                ), lineWidth: 1)
            }
        }
    }
}

/// The ground of a button that stands in a `PlayerButtonGroup`: glass of its own,
/// and none in the flat look, where the group has one for all of them.
private struct GroupedGlass: ViewModifier {
    @ObservedObject private var look = Look.shared

    @ViewBuilder
    func body(content: Content) -> some View {
        if look.flat { content } else { content.videoGlass(Circle()) }
    }
}

extension View {
    func videoGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(VideoGlass(shape: shape))
    }

    func groupedGlass() -> some View { modifier(GroupedGlass()) }
}

/// Buttons that belong together: side by side, each of glass, or on one dark
/// strip in the flat look. `ground` fades the strip.
struct PlayerButtonGroup<Buttons: View>: View {
    @ObservedObject private var look = Look.shared
    let ground: Double
    let buttons: Buttons

    init(ground: Double = 1, @ViewBuilder buttons: () -> Buttons) {
        self.ground = ground
        self.buttons = buttons()
    }

    var body: some View {
        if look.flat {
            HStack(spacing: 4) { buttons }
                .background(PlayerMetrics.pill.opacity(ground), in: Capsule())
        } else {
            HStack(spacing: 8) { buttons }
        }
    }
}

/// The title, on one line. Too long for its space it runs past, as Android's
/// marquee does; with Reduce Motion on it is cut short instead.
struct MarqueeTitle: View {
    let text: String

    var body: some View {
        // A new title starts from the beginning, with its own measurements.
        MarqueeLine(text: text).id(text)
    }
}

private struct MarqueeLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var running = false

    private let gap: CGFloat = 48
    private let pointsPerSecond: Double = 30

    private var overflows: Bool { boxWidth > 0 && textWidth > boxWidth + 1 }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(overflows && !reduceMotion ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { boxWidth = geo.size.width }
                        .onChange(of: geo.size.width) { boxWidth = $0 }
                }
            )
            .background(
                Text(text)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { textWidth = geo.size.width }
                                .onChange(of: geo.size.width) { textWidth = $0 }
                        }
                    ),
                alignment: .leading
            )
            .overlay(alignment: .leading) {
                if overflows, !reduceMotion { runner }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private var runner: some View {
        HStack(spacing: gap) {
            Text(text).lineLimit(1).fixedSize()
            Text(text).lineLimit(1).fixedSize()
        }
        .offset(x: running ? -(textWidth + gap) : 0)
        .onAppear {
            running = false
            withAnimation(
                .linear(duration: Double(textWidth + gap) / pointsPerSecond)
                    .delay(1.5)
                    .repeatForever(autoreverses: false)
            ) { running = true }
        }
        .onDisappear { running = false }
    }
}

// MARK: - The list being played

/// Optional playlist context so the player's next/previous buttons can advance
/// through a list (local videos, downloads). `load` resolves an item lazily so
/// callers needn't pre-resolve every URL up front.
struct PlayerPlaylist {
    /// What "Now playing" shows for one item.
    struct Row {
        let title: String
        var duration: String?
        var image: UIImage?
        var imageURL: URL?
    }

    let count: Int
    let startIndex: Int
    let load: (Int) async -> MediaItem?
    let row: (Int) -> Row
    /// The show these are the episodes of, when they are: its episodes are
    /// offered one after another. See `EpisodeEndView`.
    var show: ShowQueue?
    /// Shared by every copy of this playlist, so the order and the place in it
    /// survive the player screen being rebuilt — after Picture in Picture, or
    /// when VLC takes over.
    let queue: PlayerQueue

    init(
        count: Int,
        startIndex: Int,
        load: @escaping (Int) async -> MediaItem?,
        row: @escaping (Int) -> Row
    ) {
        self.count = count
        self.startIndex = startIndex
        self.load = load
        self.row = row
        queue = PlayerQueue(count: count, index: startIndex)
    }
}

/// The order a playlist is played in, and where playback is.
///
/// Items are named by their index in the source list and never renumbered:
/// moving or removing one changes `order` only, so `load` and `row` go on
/// meaning the same item.
final class PlayerQueue: ObservableObject {
    @Published var order: [Int]
    /// The item playing, as a source index.
    @Published var index: Int

    init(count: Int, index: Int) {
        order = Array(0..<max(0, count))
        self.index = index
    }

    private var place: Int? { order.firstIndex(of: index) }

    var previous: Int? {
        guard let place, place > 0 else { return nil }
        return order[place - 1]
    }

    var next: Int? {
        guard let place, place + 1 < order.count else { return nil }
        return order[place + 1]
    }

    func remove(_ item: Int) {
        guard item != index else { return }
        order.removeAll { $0 == item }
    }
}
