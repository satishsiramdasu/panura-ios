import SwiftUI

/// A sheet of glass on the backdrop: what is behind shows through, the upper
/// edge catches light. One plain colour in the flat look.
private struct GlassSurface<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    let shape: S

    init(shape: S) { self.shape = shape }

    func body(content: Content) -> some View {
        content
            .background {
                if look.flat {
                    shape.fill(Color.white.opacity(0.09))
                } else {
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(0.10), .white.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.04)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 1)
                }
            }
            .clipShape(shape)
    }
}

/// The same glass for what floats over other things, and it has to be read
/// whatever is behind. Apple's own from iOS 26; before that a blur, nearly
/// covered. One plain colour in the flat look.
private struct FloatingGlassSurface<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    let shape: S
    let tint: Color?

    init(shape: S, tint: Color?) {
        self.shape = shape
        self.tint = tint
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if look.flat {
            content
                .clipShape(shape)
                .background {
                    shape.fill(PanuraTheme.surfaceContainerHigh)
                    if let tint { shape.fill(tint.opacity(0.20)) }
                    shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                }
        } else if #available(iOS 26.0, *) {
            content
                .clipShape(shape)
                // Darkened, or white text is lost over a bright picture.
                .glassEffect(
                    .regular.tint(tint?.opacity(0.30) ?? PanuraTheme.surfaceContainer.opacity(0.45)).interactive(),
                    in: shape
                )
        } else {
            content
                .clipShape(shape)
                .background {
                    shape.fill(.ultraThinMaterial)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
                    shape.fill(PanuraTheme.surfaceContainerHigh.opacity(0.82))
                    if let tint { shape.fill(tint.opacity(0.20)) }
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(0.20), .white.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 1)
                }
        }
    }
}

/// A button's glass, on the page rather than over it: Apple's own from iOS 26,
/// which moves under the finger, and ours before that and in the flat look.
private struct ButtonGlassSurface<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    let shape: S

    init(shape: S) { self.shape = shape }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !look.flat {
            content.clipShape(shape).glassEffect(.regular.interactive(), in: shape)
        } else {
            content.glass(shape)
        }
    }
}

/// The gold of the one button a page is about, in glass from iOS 26.
private struct AccentGlassSurface<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    let shape: S

    init(shape: S) { self.shape = shape }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !look.flat {
            content.glassEffect(.regular.tint(PanuraTheme.accent).interactive(), in: shape)
        } else {
            content
                .background(PanuraTheme.accent, in: shape)
                .shadow(color: .black.opacity(look.flat ? 0 : 0.35), radius: 10, y: 3)
        }
    }
}

/// Glass buttons side by side. They are drawn together, which is how iOS 26
/// wants them, and close as they are they keep to their own shapes.
struct GlassRow<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { HStack(spacing: spacing) { content } }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}

/// What a pop-up is made of. Solid, with the backdrop's light in its corner:
/// rows of glass lie on this. One plain colour in the flat look.
private struct PopupSurface<S: InsettableShape>: ViewModifier {
    @ObservedObject private var look = Look.shared
    @Environment(\.backdropGlow) private var glow
    let shape: S

    init(shape: S) { self.shape = shape }

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
            .background {
                shape.fill(PanuraTheme.surfaceContainer)
                if look.flat {
                    shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                } else {
                    shape.fill(LinearGradient(
                        stops: [
                            .init(color: glow.opacity(0.13), location: 0),
                            .init(color: glow.opacity(0), location: 0.6),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(0.20), .white.opacity(0.05)],
                        startPoint: .top, endPoint: .bottom
                    ), lineWidth: 1)
                }
            }
    }
}

/// The corners glass is cut to.
enum GlassShape {
    /// Every row and tile in a list.
    static let card = RoundedRectangle(cornerRadius: 14, style: .continuous)
    /// The controls in the row over a list, and how tall they are.
    static let control = RoundedRectangle(cornerRadius: 12, style: .continuous)
    static let controlSize: CGFloat = 36

    static func round(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

extension View {
    func glass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(GlassSurface(shape: shape))
    }

    func floatingGlass<S: InsettableShape>(_ shape: S, tint: Color? = nil) -> some View {
        modifier(FloatingGlassSurface(shape: shape, tint: tint))
    }

    func buttonGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(ButtonGlassSurface(shape: shape))
    }

    func accentGlass<S: InsettableShape>(_ shape: S) -> some View {
        modifier(AccentGlassSurface(shape: shape))
    }

    func popupSurface<S: InsettableShape>(_ shape: S) -> some View {
        modifier(PopupSurface(shape: shape))
    }

    /// A row or a tile in a list: glass, in the selection's colour while
    /// `selected`.
    @ViewBuilder
    func glassCard(selected: Bool = false) -> some View {
        if selected {
            background(PanuraTheme.tertiary.opacity(0.14), in: GlassShape.card)
                .overlay(GlassShape.card.strokeBorder(PanuraTheme.tertiary.opacity(0.5), lineWidth: 1))
        } else {
            glass(GlassShape.card)
        }
    }
}

/// One control in the row over a list, lit while it is the one in use.
struct GlassGlyph: View {
    let icon: String
    let label: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { GlassGlyphFace(icon: icon, selected: selected) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The face of a `GlassGlyph`, for a control that is a menu.
struct GlassGlyphFace: View {
    let icon: String
    var selected = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(selected ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
            .frame(width: GlassShape.controlSize, height: GlassShape.controlSize)
            .background(Color.white.opacity(selected ? 0.10 : 0))
            .buttonGlass(GlassShape.control)
            .contentShape(Rectangle())
    }
}

/// A page's sections, as pills in one row of glass, each with how many it holds.
struct GlassTabs: View {
    let labels: [String]
    let selected: Int
    /// Nil where it is not known: a zero would be a claim.
    var count: (Int) -> String? = { _ in nil }
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(labels.indices, id: \.self) { index in
                let on = index == selected
                Button { onSelect(index) } label: {
                    HStack(spacing: 4) {
                        Text(labels[index])
                            .font(.system(size: 14, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? PanuraTheme.onSurface : PanuraTheme.onSurfaceVariant)
                        if let count = count(index) {
                            Text(count)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .background(Color.white.opacity(on ? 0.16 : 0), in: GlassShape.round(10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .glass(GlassShape.control)
    }
}

/// One of several things that can each be on or off.
struct GlassChip: View {
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PanuraTheme.accent)
                }
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? PanuraTheme.onSurface : PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: GlassShape.controlSize)
            .background(Color.white.opacity(selected ? 0.10 : 0))
            .glass(GlassShape.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Rows that belong together, on one card of glass with a hairline between them.
struct GlassGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .glass(GlassShape.card)
    }
}

/// The hairline over every row of a `GlassGroup` but the first.
struct GlassHairline: View {
    /// Past the glyph, where the rows have one.
    var inset: CGFloat = 50

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
            .padding(.leading, inset)
    }
}

/// One row of a `GlassGroup`: a glyph, a title over a note, and what it ends in.
struct GlassGroupRow<Trailing: View>: View {
    var icon: String?
    let title: String
    var note: String?
    var first = false
    var enabled = true
    /// Nil for a row that only holds a control of its own.
    var action: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            if !first { GlassHairline(inset: icon == nil ? 14 : 50) }
            if let action {
                Button(action: action) { row.contentShape(Rectangle()) }
                    .buttonStyle(RowPress())
                    .disabled(!enabled)
            } else {
                row
            }
        }
    }

    private var row: some View {
        HStack(spacing: 14) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(PanuraTheme.onSurface)
                if let note, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 56)
        .opacity(enabled ? 1 : 0.45)
    }
}

extension GlassGroupRow where Trailing == EmptyView {
    init(
        icon: String? = nil, title: String, note: String? = nil, first: Bool = false,
        enabled: Bool = true, action: (() -> Void)? = nil
    ) {
        self.init(icon: icon, title: title, note: note, first: first, enabled: enabled, action: action) {
            EmptyView()
        }
    }
}

/// One row of a `GlassGroup` that is on or off.
struct GlassSwitchRow: View {
    var icon: String?
    let title: String
    var note: String?
    var first = false
    @Binding var isOn: Bool

    var body: some View {
        VStack(spacing: 0) {
            if !first { GlassHairline(inset: icon == nil ? 14 : 50) }
            Toggle(isOn: $isOn) {
                HStack(spacing: 14) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.system(size: 17))
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .frame(width: 22)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.callout)
                            .foregroundStyle(PanuraTheme.onSurface)
                        if let note, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
            }
            .tint(PanuraTheme.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
        }
    }
}

/// A row that lights up under the finger.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.08 : 0))
    }
}
