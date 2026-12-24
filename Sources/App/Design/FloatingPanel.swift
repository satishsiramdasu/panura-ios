import SwiftUI

// MARK: - the window

private struct ClosePanelKey: EnvironmentKey {
    static let defaultValue: ((() -> Void)?) -> Void = { $0?() }
}

extension EnvironmentValues {
    /// Closes the pop-up this is in, then does what it is given: whatever opens
    /// something of its own has to wait until this one is gone.
    var closePanel: ((() -> Void)?) -> Void {
        get { self[ClosePanelKey.self] }
        set { self[ClosePanelKey.self] = newValue }
    }
}

/// The dimmed page and the panel over it, for every kind of pop-up.
///
/// It floats where the bar is and grows upward, so what is under the thumb stays
/// there as its contents change, and it sits on the keyboard while that is open.
private struct PanelWindow<Content: View>: View {
    @State private var shown = false
    /// False for one that has to be answered.
    var closable = true
    let onClosed: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.6 : 0)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { if closable { close(nil) } }
                .accessibilityLabel("Close")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(!closable)
            VStack(spacing: 0) { content }
                .frame(maxWidth: 480)
                .popupSurface(GlassShape.round(28))
                .contentShape(GlassShape.round(28))
                // A tap on the panel is not a tap beside it.
                .onTapGesture {}
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .offset(y: shown ? 0 : 40)
                .opacity(shown ? 1 : 0)
        }
        .foregroundStyle(PanuraTheme.onSurface)
        .tint(PanuraTheme.accent)
        .environment(\.closePanel, close)
        .onAppear { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
    }

    private func close(_ next: (() -> Void)?) {
        withAnimation(.easeIn(duration: 0.14)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            onClosed()
            // The window itself has to leave before another can open.
            if let next { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: next) }
        }
    }
}

/// Opens the window with no movement of its own, so the panel's is the only one.
private struct PanelPresenter<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let closable: Bool
    let panel: () -> Panel
    @State private var open = false

    init(isPresented: Binding<Bool>, closable: Bool = true, @ViewBuilder panel: @escaping () -> Panel) {
        _isPresented = isPresented
        self.closable = closable
        self.panel = panel
    }

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $open, onDismiss: { isPresented = false }) {
                PanelWindow(closable: closable, onClosed: { set(false) }) { panel() }
                    .presentationBackground(.clear)
                    .preferredColorScheme(.dark)
            }
            .onChange(of: isPresented) { set($0) }
            .onAppear { if isPresented { set(true) } }
    }

    private func set(_ value: Bool) {
        guard open != value else { return }
        withoutSheetAnimation { open = value }
    }
}

/// The same for a pop-up about one thing, which it keeps while it closes.
private struct PanelItemPresenter<Item: Identifiable, Panel: View>: ViewModifier {
    @Binding var item: Item?
    let panel: (Item) -> Panel
    @State private var held: Item?

    init(item: Binding<Item?>, @ViewBuilder panel: @escaping (Item) -> Panel) {
        _item = item
        self.panel = panel
    }

    func body(content: Content) -> some View {
        content
            .modifier(PanelPresenter(isPresented: Binding(
                get: { item != nil },
                set: { if !$0 { item = nil } }
            )) {
                if let shown = item ?? held { panel(shown) }
            })
            .onChange(of: item?.id) { _ in if let item { held = item } }
    }
}

extension View {
    /// A pop-up over the page. Put a `FloatingPanel` in it.
    func floatingPanel<Panel: View>(
        isPresented: Binding<Bool>, closable: Bool = true, @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        modifier(PanelPresenter(isPresented: isPresented, closable: closable, panel: panel))
    }

    func floatingPanel<Item: Identifiable, Panel: View>(
        item: Binding<Item?>, @ViewBuilder panel: @escaping (Item) -> Panel
    ) -> some View {
        modifier(PanelItemPresenter(item: item, panel: panel))
    }

    /// Asks before something that cannot be taken back; `action` says what it does.
    func confirmPanel(
        isPresented: Binding<Bool>, title: String, text: String, action: String,
        icon: String = "trash", danger: Bool = true, onConfirm: @escaping () -> Void
    ) -> some View {
        floatingPanel(isPresented: isPresented) {
            FloatingAlert(title: title, text: text) {
                AlertButton("Cancel")
                AlertButton(action, icon: icon, main: !danger, danger: danger, action: onConfirm)
            }
        }
    }
}

// MARK: - a panel

/// A pop-up's contents under its name:
///
///     (←) Title                (✕)
///         note
///     what it is about
struct FloatingPanel<Content: View>: View {
    @Environment(\.closePanel) private var close
    let title: String
    var note: String?
    /// One step back inside the panel, for one that has steps.
    var onBack: (() -> Void)?
    /// How tall what is under the title may get before it scrolls. A frame around
    /// the panel would not do: that one is always as tall as it may be.
    var limit: CGFloat = .infinity
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let onBack { GlassGlyph(icon: "arrow.left", label: "Back", action: onBack) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let note, !note.isEmpty {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                GlassGlyph(icon: "xmark", label: "Close") { close(nil) }
            }
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)
            FittingScroll(limit: limit) {
                VStack(spacing: 8) { content }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
    }
}

/// As tall as what is in it, until there is no more room; then it scrolls.
struct FittingScroll<Content: View>: View {
    var limit: CGFloat = .infinity
    @State private var height: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content.background(GeometryReader { geo in
                Color.clear
                    .onAppear { height = geo.size.height }
                    .onChange(of: geo.size.height) { height = $0 }
            })
        }
        .frame(maxHeight: min(height, limit))
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - a question

/// A question or a notice, with its answers side by side underneath. The answers
/// are `AlertButton`s.
struct FloatingAlert<Answers: View>: View {
    var icon: String?
    let title: String
    var text: String?
    @ViewBuilder var answers: Answers

    var body: some View {
        VStack(spacing: 0) {
            FittingScroll {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(PanuraTheme.accent)
                                .frame(width: GlassShape.controlSize, height: GlassShape.controlSize)
                                .background(PanuraTheme.accent.opacity(0.16), in: GlassShape.control)
                        }
                        Text(title).font(.headline)
                    }
                    if let text {
                        Text(text)
                            .font(.subheadline)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 18)
            }
            HStack(spacing: 8) { answers }
                .padding(14)
        }
    }
}

/// One answer: gold for what it is there to do (`main`), red for what takes
/// something away (`danger`), plain glass for the way out. It closes the pop-up
/// first.
struct AlertButton: View {
    @Environment(\.closePanel) private var close
    let text: String
    let icon: String?
    let main: Bool
    let danger: Bool
    let enabled: Bool
    let action: () -> Void

    init(
        _ text: String, icon: String? = nil, main: Bool = false, danger: Bool = false,
        enabled: Bool = true, action: @escaping () -> Void = {}
    ) {
        self.text = text
        self.icon = icon
        self.main = main
        self.danger = danger
        self.enabled = enabled
        self.action = action
    }

    private var ink: Color {
        if danger { return PanuraTheme.error }
        return main ? PanuraTheme.onAccent : PanuraTheme.onSurface
    }

    var body: some View {
        Button { close(action) } label: {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .medium)) }
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .modifier(AnswerGround(main: main, danger: danger))
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct AnswerGround: ViewModifier {
    let main: Bool
    let danger: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if danger {
            content.background(PanuraTheme.error.opacity(0.16), in: GlassShape.card)
        } else if main {
            content.background(PanuraTheme.accent, in: GlassShape.card)
        } else {
            content.glass(GlassShape.card)
        }
    }
}

// MARK: - what panels hold

/// What a panel is for, once it is filled in.
struct PanelButton: View {
    let text: String
    var icon: String?
    var enabled = true
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small).tint(PanuraTheme.onSurfaceVariant)
                } else if let icon {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                }
                Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(enabled ? PanuraTheme.onAccent : PanuraTheme.onSurfaceVariant)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(enabled ? PanuraTheme.accent : Color.white.opacity(0.10), in: GlassShape.card)
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// One of several things a panel offers, in red when it takes something away.
struct PanelAction: View {
    let text: String
    let icon: String
    var note: String?
    var danger = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(danger ? PanuraTheme.error : PanuraTheme.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(danger ? PanuraTheme.error : PanuraTheme.onSurface)
                    if let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .lineLimit(2)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .glass(GlassShape.card)
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// One of several choices, of which one is on: the row, its mark at the end.
struct ChoiceRow: View {
    let title: String
    var note: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(PanuraTheme.onSurface)
                    if let note {
                        Text(note).font(.caption).foregroundStyle(PanuraTheme.onSurfaceVariant)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                RadioMark(on: selected)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .glassCard(selected: selected)
            .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The round mark of one choice among several.
struct RadioMark: View {
    let on: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant, lineWidth: 2)
            if on { Circle().fill(PanuraTheme.accent).padding(5) }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}

/// A line to type into, in a panel.
struct PanelField: View {
    let label: String
    @Binding var text: String
    var prompt = ""
    var secure = false
    var keyboard: UIKeyboardType = .default
    var content: UITextContentType?
    var onSubmit: () -> Void = {}
    @State private var revealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .padding(.leading, 4)
            HStack(spacing: 4) {
                Group {
                    if secure && !revealed {
                        SecureField("", text: $text, prompt: hint)
                    } else {
                        TextField("", text: $text, prompt: hint)
                    }
                }
                .font(.subheadline)
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .frame(maxWidth: .infinity, minHeight: 46)
                if secure, !text.isEmpty {
                    FieldGlyph(
                        icon: revealed ? "eye.slash" : "eye",
                        label: revealed ? "Hide" : "Show"
                    ) { revealed.toggle() }
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .glass(GlassShape.card)
        }
        .accessibilityElement(children: .contain)
    }

    private var hint: Text { Text(prompt).foregroundColor(PanuraTheme.onSurfaceVariant.opacity(0.7)) }
}

// MARK: - a taller one

/// The look of a sheet that is dragged up and down, for what is too long for a
/// `FloatingPanel`.
private struct GlassSheetLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(PanuraTheme.onSurface)
            .tint(PanuraTheme.accent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground { SheetGround() }
    }
}

private struct SheetGround: View {
    @ObservedObject private var look = Look.shared
    @Environment(\.backdropGlow) private var glow

    var body: some View {
        ZStack {
            PanuraTheme.surfaceContainer
            if !look.flat {
                LinearGradient(
                    stops: [
                        .init(color: glow.opacity(0.13), location: 0),
                        .init(color: glow.opacity(0), location: 0.6),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }
        }
    }
}

extension View {
    /// On the contents of a `.sheet`.
    func glassSheet() -> some View { modifier(GlassSheetLook()) }
}
