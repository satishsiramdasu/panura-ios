import SwiftUI

/// The app's one permanent row.
///
///     [mark] Panura   ╭Home╮ Web  Local      [dl] [cast] [menu]
///            Video Browser ┘ └
///
/// Identity on the left (mark, name, version under the name), the three places
/// you stay in the middle, the actions true everywhere on the right. The open
/// tab is drawn as the old strip's seat — the seat colour, rounded at the top,
/// running to the bottom edge so it joins what it opened onto. The tagline line
/// gives way to the television's name while casting. Mirrors Android's
/// `ShellHeader`.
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

    static var height: CGFloat { 58 }

    static var tabs: [(AppDestination, String)] { [(.home, "Home"), (.web, "Web"), (.videos, "Local")] }

    var body: some View {
        HStack(spacing: 0) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            identity
                .padding(.leading, 8)
                .padding(.trailing, 8)
                .fixedSize()
            tabRow
            HStack(spacing: 0) {
                DownloadsHeaderButton(action: onDownloads)
                CastToolbarButton()
                    .frame(width: 44, height: 44)
                menuButton
            }
            // The tabs give way on a narrow row, never the buttons.
            .layoutPriority(1)
            .fixedSize()
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: Self.height)
        .background(ground)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Panura")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(1)
            if let connectedTV, !connectedTV.isEmpty {
                HStack(spacing: 3) {
                    Circle()
                        .fill(PanuraTheme.accent)
                        .frame(width: 5, height: 5)
                    Text(connectedTV)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(PanuraTheme.accent)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 60, alignment: .leading)
                }
            } else {
                // The tagline, as on Android. The version lives in About.
                Text("Video Browser")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tabRow: some View {
        HStack(spacing: 0) {
            ForEach(Self.tabs, id: \.0) { tab in
                let destination = tab.0
                let label = tab.1
                let selected = section == destination
                Button { onSelect(destination) } label: {
                    Text(label)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? PanuraTheme.onSurface : PanuraTheme.onSurfaceVariant)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            TopRoundedRectangle(radius: 14)
                                .fill(selected ? seat : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(height: Self.height * 0.72)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeInOut(duration: 0.2), value: section)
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
