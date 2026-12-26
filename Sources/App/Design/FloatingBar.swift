import SwiftUI

/// How tall the bar's controls are, and the space it takes at the foot of a list.
enum BarMetrics {
    static let height: CGFloat = 44
    static let space: CGFloat = height + 14
    /// The card over the bar while something plays out of sight, and its gap.
    static let playingCard: CGFloat = 56
    static let playingSpace: CGFloat = playingCard + 6
    /// The card on Home for the page to go back to, and its gap.
    static let pageCard: CGFloat = 48
    static let pageCardSpace: CGFloat = pageCard + 6

    /// What the bar covers of the list under it, with what it carries.
    static func under(foot: CGFloat, playing: Bool) -> CGFloat {
        space + foot + (playing ? playingSpace : 0)
    }
}

// MARK: - what the shell tells its pages

private struct PlayingCardShownKey: EnvironmentKey { static let defaultValue = false }
private struct BarFootKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// Something plays out of sight, so every bar carries its card.
    var playingCardShown: Bool {
        get { self[PlayingCardShownKey.self] }
        set { self[PlayingCardShownKey.self] = newValue }
    }

    /// What the bar keeps clear below it: the home indicator, where no banner is.
    var barFoot: CGFloat {
        get { self[BarFootKey.self] }
        set { self[BarFootKey.self] = newValue }
    }
}

/// What a list under the bar leaves at its end, so its last row scrolls clear.
struct FloatingListEnd: View {
    @Environment(\.playingCardShown) private var playing
    @Environment(\.barFoot) private var foot
    var extra: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(height: BarMetrics.under(foot: foot, playing: playing) + extra + 12)
            .accessibilityHidden(true)
    }
}

// MARK: - the page

/// A page's lists with its bar floating at the bottom, where the address bar is
/// on Home, and on the keyboard while that is open. Lists fade out under it.
struct FloatingPage<Content: View, Over: View, Bar: View>: View {
    @Environment(\.playingCardShown) private var playing
    @Environment(\.barFoot) private var foot
    @ObservedObject private var keyboard = KeyboardWatch.shared
    /// The page's own foot in the window, to know how much the keyboard covers.
    @State private var bottom: CGFloat = 0
    /// False where another bar is there instead: what to do with a selection.
    var hasBar = true
    /// How tall `over` is.
    var extra: CGFloat = 0
    /// `over` is things in a row and no card, and rows would show between them:
    /// the list is gone above it, not under it.
    var endsAbove = false
    @ViewBuilder var content: Content
    /// What else stands on the bar, highest of all.
    @ViewBuilder var over: Over
    @ViewBuilder var bar: Bar

    private var covered: CGFloat { keyboard.covers(downTo: bottom) }
    /// Not over the keyboard, where the list has little room as it is.
    private var showsPlaying: Bool { playing && covered == 0 }

    var body: some View {
        ZStack(alignment: .bottom) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { fade }
            if hasBar {
                VStack(spacing: 0) {
                    over
                    if showsPlaying { PlayingCardHost() }
                    bar.padding(.bottom, covered > 0 ? 0 : foot)
                }
                .stopsTouches()
            }
        }
        .padding(.bottom, covered)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { bottom = geo.frame(in: .global).maxY }
                .onChange(of: geo.frame(in: .global).maxY) { bottom = $0 }
        })
    }

    /// The end of a list, gone by the time it is under the bar.
    private var fade: some View {
        VStack(spacing: 0) {
            Color.black
            if hasBar {
                let under = BarMetrics.under(foot: covered > 0 ? 0 : foot, playing: showsPlaying) + extra
                LinearGradient(
                    colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom
                )
                .frame(height: endsAbove ? 24 : under)
                if endsAbove { Color.clear.frame(height: under) }
            }
        }
    }
}

extension FloatingPage where Over == EmptyView {
    init(hasBar: Bool = true, @ViewBuilder content: () -> Content, @ViewBuilder bar: () -> Bar) {
        self.init(hasBar: hasBar, content: content, over: { EmptyView() }, bar: bar)
    }
}

/// Where the keyboard is. The app's pages stay as tall as they are when it opens,
/// or the banner under them would ride up on it; a bar asks this instead.
@MainActor
final class KeyboardWatch: ObservableObject {
    static let shared = KeyboardWatch()

    /// Its upper edge in the window, while it is up.
    @Published private var top: CGFloat?

    /// How much of what ends at `bottom` it hides.
    func covers(downTo bottom: CGFloat) -> CGFloat {
        guard let top else { return 0 }
        return max(0, bottom - top)
    }

    private init() {
        let centre = NotificationCenter.default
        centre.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
            let time = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            MainActor.assumeIsolated { self?.moved(to: frame, in: time) }
        }
        centre.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main
        ) { [weak self] note in
            let time = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
            MainActor.assumeIsolated { self?.set(nil, in: time) }
        }
    }

    private func moved(to frame: CGRect, in time: Double) {
        guard let window = AppWindow.current else { return }
        let here = window.convert(frame, from: window.screen.coordinateSpace)
        // Off the screen, or an iPad's small one floating over the page.
        let docked = here.minY < window.bounds.height && here.maxY >= window.bounds.height - 1
        set(docked ? here.minY : nil, in: time)
    }

    private func set(_ value: CGFloat?, in time: Double) {
        guard top != value else { return }
        withAnimation(.easeOut(duration: max(time, 0.01))) { top = value }
    }
}

@MainActor
enum Keyboard {
    static func dismiss(file: String = #fileID, line: Int = #line) {
        #if DEBUG
        NSLog("typing: ended by %@:%ld", file, line)
        #endif
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }
}

extension View {
    /// A page's own empty places: a tap there ends the typing, and does not reach
    /// the page behind.
    func holdsTouches() -> some View {
        background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { Keyboard.dismiss() }
                .accessibilityHidden(true)
        }
    }

    /// For what floats over a list. The list has faded out under it, but its rows
    /// are still there, and a tap between two buttons would press one unseen.
    func stopsTouches() -> some View {
        contentShape(Rectangle()).onTapGesture {}
    }
}

// MARK: - the bar

/// The bar itself:
///
///     (⌂) ( Search videos ) (+)
///
/// The first button says where it goes: Home from the top of a section, Back
/// from anywhere inside it.
struct FloatingControls<Field: View, End: View>: View {
    /// At the top of a section, where `onBack` leaves for Home.
    var home = false
    let onBack: () -> Void
    @ViewBuilder var field: Field
    /// The page's own button, if it has one.
    @ViewBuilder var end: End

    var body: some View {
        GlassRow {
            FloatingSeat {
                FloatingBarButton(
                    icon: home ? "house" : "arrow.left",
                    label: home ? "Home" : "Back",
                    action: back
                )
            }
            field
            end
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .swipesBack(back)
    }

    /// The page may stay alive behind the next one, with its search still typing.
    private func back() {
        Keyboard.dismiss()
        onBack()
    }
}

extension FloatingControls where End == EmptyView {
    init(home: Bool = false, onBack: @escaping () -> Void, @ViewBuilder field: () -> Field) {
        self.init(home: home, onBack: onBack, field: field, end: { EmptyView() })
    }
}

/// A round place in the bar, as wide as the bar is tall.
struct FloatingSeat<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: BarMetrics.height, height: BarMetrics.height)
            .floatingGlass(Circle())
    }
}

/// The button in a `FloatingSeat`.
struct FloatingBarButton: View {
    let icon: String
    let label: String
    /// `icon` is one of the app's own drawings and not Apple's.
    var own = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { FloatingBarGlyph(icon: icon, own: own) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The face of a `FloatingBarButton`, for a seat that is a menu.
struct FloatingBarGlyph: View {
    let icon: String
    var own = false

    var body: some View {
        Group {
            if own {
                Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)
            } else {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
            }
        }
        .foregroundStyle(PanuraTheme.onSurface)
        .frame(width: BarMetrics.height, height: BarMetrics.height)
        .contentShape(Circle())
    }
}

/// The one button in the bar that is the point of the page, in the accent.
struct FloatingAccentSeat: View {
    let icon: String
    let label: String
    let action: () -> Void

    init(icon: String, label: String, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(PanuraTheme.onAccent)
                .frame(width: BarMetrics.height, height: BarMetrics.height)
                .accentGlass(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The bar's middle where a tap types into it.
struct FloatingField<Trailing: View>: View {
    @Binding var text: String
    let prompt: String
    var icon = "magnifyingglass"
    var keyboard: UIKeyboardType = .default
    var submit: SubmitLabel = .search
    var focus: FocusState<Bool>.Binding?
    var onSubmit: () -> Void = {}
    @ViewBuilder var trailing: Trailing
    @FocusState private var ownFocus: Bool

    private var focused: FocusState<Bool>.Binding { focus ?? $ownFocus }

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(width: 42, height: BarMetrics.height)
                .contentShape(Rectangle())
                .onTapGesture { focused.wrappedValue = true }
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(PanuraTheme.onSurfaceVariant))
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurface)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(keyboard)
                .submitLabel(submit)
                .focused(focused)
                .onSubmit(onSubmit)
                .frame(maxWidth: .infinity, minHeight: BarMetrics.height)
            if !text.isEmpty {
                FieldGlyph(icon: "xmark", label: "Clear") { text = "" }
            }
            trailing
        }
        .padding(.trailing, 4)
        .frame(height: BarMetrics.height)
        .floatingGlass(Capsule())
    }
}

extension FloatingField where Trailing == EmptyView {
    init(
        text: Binding<String>, prompt: String, icon: String = "magnifyingglass", keyboard: UIKeyboardType = .default,
        submit: SubmitLabel = .search, focus: FocusState<Bool>.Binding? = nil,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.init(
            text: text, prompt: prompt, icon: icon, keyboard: keyboard, submit: submit,
            focus: focus, onSubmit: onSubmit, trailing: { EmptyView() }
        )
    }
}

/// The bar's middle where a tap opens a search of its own.
struct FloatingPrompt: View {
    let prompt: String
    var icon = "magnifyingglass"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 42)
                Text(prompt)
                    .font(.subheadline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
            .frame(height: BarMetrics.height)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .floatingGlass(Capsule())
    }
}

/// A small button inside the bar's middle.
struct FieldGlyph: View {
    let icon: String
    let label: String
    var tint: Color = PanuraTheme.onSurfaceVariant
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
