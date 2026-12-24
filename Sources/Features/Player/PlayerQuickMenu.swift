import SwiftUI

/// The bottom bar's buttons that open a menu.
enum QuickMenuKind: String {
    case audio, subtitles, quality, speed

    var title: String {
        switch self {
        case .audio: return "Audio"
        case .subtitles: return "Subtitles"
        case .quality: return "Quality"
        case .speed: return "Speed"
        }
    }
}

/// Where each menu's button stands.
struct QuickMenuAnchors: PreferenceKey {
    static let defaultValue: [QuickMenuKind: Anchor<CGRect>] = [:]
    static func reduce(
        value: inout [QuickMenuKind: Anchor<CGRect>], nextValue: () -> [QuickMenuKind: Anchor<CGRect>]
    ) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct QuickOption: Identifiable {
    let id: Int
    let label: String
    var detail = ""
    var selected = false
    let action: () -> Void
}

/// A row under the list: something else to do, or the way to the settings.
struct QuickFoot {
    let label: String
    /// It opens something, so it carries an arrow.
    let leadsOn: Bool
    let action: () -> Void
}

/// The open menu of the bottom bar, as on Android and Android TV: a card right
/// above its button and centred on it, while the rest of the controls step
/// back. Not a SwiftUI `Menu`, which never says when it closes, so nothing
/// could be brought back after it.
///
/// Covers the whole player: a tap anywhere else closes it and does no more.
struct PlayerQuickMenu: View {
    let title: String
    let options: [QuickOption]
    var foot: [QuickFoot] = []
    /// The button, in this view's own space.
    let button: CGRect
    let onClose: () -> Void

    private static var rowHeight: CGFloat { 42 }
    private static var rowGap: CGFloat { 2 }
    private static var inset: CGFloat { 6 }
    private static var titleHeight: CGFloat { 26 }
    private var footHeight: CGFloat { foot.isEmpty ? 0 : 7 + CGFloat(foot.count) * Self.rowHeight }
    private static var edge: CGFloat { 8 }
    private static var step: CGFloat { rowHeight + rowGap }

    var body: some View {
        GeometryReader { geo in
            let width = min(cardWidth, geo.size.width - Self.edge * 2)
            let rows = rowsShown(above: button.minY)
            let height = Self.inset * 2 + Self.titleHeight + rows * Self.step + footHeight
            let x = min(
                max(button.midX - width / 2, Self.edge),
                max(Self.edge, geo.size.width - width - Self.edge)
            )

            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture(perform: onClose)
                    .accessibilityHidden(true)

                card(rows: rows)
                    .frame(width: width, height: height)
                    .offset(x: x, y: max(0, button.minY - Self.edge - height))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onClose)
    }

    private func card(rows: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 12)
                .frame(height: Self.titleHeight)
                .accessibilityAddTraits(.isHeader)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: Self.rowGap) {
                        ForEach(options) { option in
                            Button {
                                onClose()
                                option.action()
                            } label: {
                                row(option)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(option.selected ? .isSelected : [])
                        }
                    }
                }
                .frame(height: rows * Self.step)
                // Opens with the current pick in view.
                .onAppear {
                    if CGFloat(options.count) > rows, let picked = options.first(where: \.selected) {
                        scroll.scrollTo(picked.id, anchor: .center)
                    }
                }
            }

            if !foot.isEmpty {
                Rectangle()
                    .fill(.white.opacity(0.1))
                    .frame(height: 1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                ForEach(foot, id: \.label) { item in
                    Button {
                        onClose()
                        item.action()
                    } label: {
                        HStack {
                            Text(item.label).font(.subheadline)
                            Spacer(minLength: 8)
                            if item.leadsOn {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: Self.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(Self.inset)
        .foregroundStyle(.white)
        .popupSurface(GlassShape.round(16))
        // Its own taps, so one between two rows does not close it.
        .contentShape(GlassShape.round(16))
        .onTapGesture {}
    }

    private func row(_ option: QuickOption) -> some View {
        HStack(spacing: 10) {
            // The current pick: a filled dot in a ring; others an empty ring.
            Circle()
                .strokeBorder(option.selected ? PanuraTheme.accent : .white.opacity(0.45), lineWidth: 1.5)
                .frame(width: 14, height: 14)
                .overlay {
                    if option.selected { Circle().fill(PanuraTheme.accent).frame(width: 6, height: 6) }
                }
            Text(option.label)
                .font(.subheadline.weight(option.selected ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 8)
            if !option.detail.isEmpty {
                Text(option.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
    }

    /// As many rows as there is room for above the button. When that is not
    /// all of them the last is cut in half, so it shows that there are more.
    private func rowsShown(above top: CGFloat) -> CGFloat {
        let room = top - Self.edge * 2 - Self.inset * 2 - Self.titleHeight - footHeight
        let fits = max(1.5, room / Self.step)
        let all = CGFloat(options.count)
        return all <= fits ? all : (fits - 0.5).rounded(.down) + 0.5
    }

    /// The widest row's. A scroll view takes whatever width it is offered, so
    /// it has to be told.
    private var cardWidth: CGFloat {
        let body = UIFont.preferredFont(forTextStyle: .subheadline)
        let bold = UIFont.systemFont(ofSize: body.pointSize, weight: .semibold)
        let small = UIFont.preferredFont(forTextStyle: .caption1)
        func measure(_ text: String, _ font: UIFont) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }
        var widest = options.map { option in
            14 + 10 + measure(option.label, bold)
                + (option.detail.isEmpty ? 0 : 24 + measure(option.detail, small))
        }.max() ?? 0
        for item in foot { widest = max(widest, measure(item.label, body) + 32) }
        return min(340, max(180, widest + 24 + Self.inset * 2 + 4))
    }
}
