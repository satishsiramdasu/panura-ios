import SwiftUI

/// The app's one permanent row: the tab strip, folded into the header.
///
///     ╭[mark] Panura╮╭🌐╮╭🎞╮              [dl] [cast] [menu]
///     │ Video Browser││  ││  │
///
/// Home is the mark itself. The open seat shows its glyph, title and tagline;
/// the others their glyph alone (their title too on a regular-width screen).
/// Overlapping seats, the open one in front in the panel's colour and joined
/// to it, the others shaded toward it with a lit edge on their exposed side,
/// all moving on one spring. The tagline gives way to the television's name
/// while casting. Mirrors Android's `ShellHeader`.
struct ShellHeader<MenuContent: View>: View {
    /// The section on screen; its tab is the lit one.
    let section: AppDestination
    var connectedTV: String?
    /// The ground: neutral everywhere, violet for private browsing.
    var ground: Color = AppChrome.bar
    var seat: Color = AppChrome.seat
    /// Picks one of the tabs.
    let onSelect: (AppDestination) -> Void
    /// Opens the Downloads page.
    var onDownloads: () -> Void = {}
    /// The rows behind the menu button, supplied by the shell.
    @ViewBuilder var menu: MenuContent

    @Environment(\.horizontalSizeClass) private var sizeClass

    static var height: CGFloat { 58 }

    struct Tab {
        let destination: AppDestination
        let title: String
        let tagline: String
        /// SF Symbol; nil draws the Panura mark.
        let icon: String?
    }

    static var tabs: [Tab] {
        [
            Tab(destination: .home, title: "Home", tagline: "Video Browser", icon: nil),
            Tab(destination: .web, title: "Web", tagline: "Browse & Play", icon: "globe"),
            Tab(destination: .videos, title: "Local", tagline: "Device Videos", icon: "film"),
        ]
    }

    private static var seatTopGap: CGFloat { 6 }
    private static var corner: CGFloat { 20 }
    /// Points the row spends tucking seats behind each other.
    private static var overlapBudget: CGFloat { 16 }
    /// Extra width the open seat takes.
    private static var selectedBonus: CGFloat { 12 }
    /// Room a closed seat keeps on the side the open seat lies over.
    private static var clearance: CGFloat { 5 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            strip
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                DownloadsHeaderButton(action: onDownloads)
                CastToolbarButton()
                    .frame(width: 44, height: 44)
                menuButton
            }
            .frame(maxHeight: .infinity)
            // The tabs give way on a narrow row, never the buttons.
            .layoutPriority(1)
            .fixedSize()
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: Self.height)
        .background(ground)
    }

    private var selectedIndex: Int {
        Self.tabs.firstIndex { $0.destination == section } ?? 0
    }

    private var strip: some View {
        let tabs = Self.tabs
        let open = selectedIndex
        let laps = Self.overlaps(tabs.count, open)
        let labelled = sizeClass == .regular
        return HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                seatView(tab, index: index, open: open, labelled: labelled)
                    .padding(.leading, index == 0 ? 0 : -laps[index - 1])
                    .zIndex(index == open ? 100 : -Double(abs(index - open)))
            }
        }
        .padding(.top, Self.seatTopGap)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(.spring(response: 0.38, dampingFraction: 0.84), value: section)
    }

    private func seatView(_ tab: Tab, index: Int, open: Int, labelled: Bool) -> some View {
        let selected = index == open
        let clearStart = index > open ? Self.clearance : 0
        let clearEnd = index < open ? Self.clearance : 0
        let shape = TopRoundedRectangle(radius: Self.corner)
        return Button { onSelect(tab.destination) } label: {
            HStack(spacing: 0) {
                glyph(tab, selected: selected)
                if labelled && !selected {
                    Text(tab.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(1)
                        .padding(.leading, 8)
                        .transition(.opacity)
                }
                if selected {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(index == 0 ? "Panura" : tab.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PanuraTheme.onSurface)
                            .lineLimit(1)
                        subtitle(tab)
                    }
                    .fixedSize()
                    .padding(.leading, 10)
                    .transition(.opacity)
                }
            }
            .padding(.leading, 12 + clearStart)
            .padding(.trailing, 12 + clearEnd)
            .frame(minWidth: 60 + (selected ? Self.selectedBonus : 0) + clearStart + clearEnd)
            .frame(maxHeight: .infinity)
            .background(
                ZStack {
                    shape.fill(ground)
                    shape.fill(selected ? AnyShapeStyle(seat) : AnyShapeStyle(leaning(index, open)))
                    shape.stroke(litEdge(selected: selected, index: index, open: open), lineWidth: 1)
                }
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func glyph(_ tab: Tab, selected: Bool) -> some View {
        if let icon = tab.icon {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(selected ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                .frame(width: 24, height: 24)
        } else {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
        }
    }

    /// Tagline, or the TV while casting.
    @ViewBuilder
    private func subtitle(_ tab: Tab) -> some View {
        if let connectedTV, !connectedTV.isEmpty {
            HStack(spacing: 4) {
                Circle()
                    .fill(PanuraTheme.accent)
                    .frame(width: 6, height: 6)
                Text(connectedTV)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(PanuraTheme.accent)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 96, alignment: .leading)
            }
        } else {
            Text(tab.tagline)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .lineLimit(1)
        }
    }

    /// How far each seat is tucked under the one before it; deeper further from the open seat.
    private static func overlaps(_ seats: Int, _ open: Int) -> [CGFloat] {
        guard seats > 1 else { return [] }
        let weights: [CGFloat] = (1..<seats).map { join in
            let distance = join <= open ? CGFloat(open - join) : CGFloat(join - open - 1)
            return max(distance, 0) + 1
        }
        let total = weights.reduce(0, +)
        return weights.map { (overlapBudget * $0 / total).rounded(.down) }
    }

    /// An unselected seat, shaded toward the open one.
    private func leaning(_ index: Int, _ open: Int) -> LinearGradient {
        let far = PanuraTheme.surfaceContainerHigh.opacity(0.20)
        let near = seat.opacity(0.55)
        let colors = open > index ? [far, near] : [near, far]
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }

    /// The lit edge: brightest at the top, gone on whichever side is tucked under.
    private func litEdge(selected: Bool, index: Int, open: Int) -> LinearGradient {
        let lit = Color.white.opacity(selected ? 0.10 : 0.16)
        if selected {
            return LinearGradient(colors: [lit, .clear], startPoint: .top, endPoint: .bottom)
        }
        let coveredRight = open > index
        return LinearGradient(
            stops: [.init(color: lit, location: 0), .init(color: .clear, location: 0.55)],
            startPoint: coveredRight ? .topLeading : .topTrailing,
            endPoint: coveredRight ? .bottomTrailing : .bottomLeading
        )
    }

    /// Everything that is not a place. A `Menu`, so it hangs off its button.
    /// A plain glyph at the cast mark's colour and weight: nothing in this row
    /// is more important than the rest, and a filled circle said it was.
    private var menuButton: some View {
        Menu {
            menu
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(PanuraTheme.onSurface)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Menu")
    }
}

/// The places this app has, hung under the header's seat.
///
/// What replaced the tab strip. Each row says what the place is for and wears
/// its colour — four identical grey glyphs would read as a settings menu — and
/// the open one is ticked, because this is the only surface left showing the
/// whole set: without the tick it is a launcher rather than navigation.
struct ShellSwitcher: View {
    let current: AppDestination
    let onSelect: (AppDestination) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            AnchoredPanel(side: .leading, pointerInset: 30, width: min(UIScreen.main.bounds.width - 24, 320)) {
                VStack(spacing: 0) {
                    ForEach(AppDestination.places, id: \.self) { place in
                        Button {
                            onDismiss()
                            onSelect(place)
                        } label: {
                            row(place)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
            .padding(.leading, 12)
            .padding(.top, ShellHeader<EmptyView>.height - 6)
            .transition(.scale(scale: 0.86, anchor: .topLeading).combined(with: .opacity))
        }
    }

    private func row(_ place: AppDestination) -> some View {
        HStack(spacing: 14) {
            Image(systemName: place.placeIcon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(place.markColor)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.placeName)
                    .font(.body)
                    .foregroundStyle(PanuraTheme.onSurface)
                Text(place.placeTagline)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if place == current {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PanuraTheme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

/// Rounded at the top only, running square into the bar beneath it.
/// `UnevenRoundedRectangle` would do this, from iOS 17; this app runs on 16.4.
struct TopRoundedRectangle: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
            startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension AppDestination {
    /// The sections the switcher lists, in order.
    static let places: [AppDestination] = [.home, .web, .videos, .ftp]

    /// As the switcher and the header name it — and Home's tiles agree.
    var placeName: String {
        switch self {
        case .web: return "Web Browser"
        // Not "Phone Videos": this runs on iPads too, and a label that
        // misdescribes the hardware is one somebody reads twice.
        case .videos: return "Local Videos"
        case .ftp: return "Media Servers"
        default: return title
        }
    }

    var placeTagline: String {
        switch self {
        case .home: return "Shortcuts and recent videos"
        case .web: return "Find something to play"
        case .videos: return "Files on this device"
        case .ftp: return "Playlists and network shares"
        default: return detail
        }
    }

    var placeIcon: String {
        switch self {
        case .home: return "house"
        case .web: return "globe"
        case .videos: return "film"
        case .ftp: return "server.rack"
        default: return icon(selected: false)
        }
    }

    /// The section's colour, at a weight that reads on a dark row. The seat
    /// colours are nearly black by design, and a glyph painted in one is a
    /// smudge.
    var markColor: Color {
        switch self {
        case .web: return Color(hex: 0xE8A33C)
        case .videos: return Color(hex: 0x59C98A)
        case .ftp: return Color(hex: 0xE58AB4)
        case .stream: return Color(hex: 0x4FC3D9)
        default: return PanuraTheme.accent
        }
    }
}
