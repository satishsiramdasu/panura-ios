import SwiftUI

/// The cards that open over the video, one per subject, as on Android.
enum PlayerPanelKind: String, Identifiable {
    case settings, sleep, equalizer, audio, subtitles, aspect, playlist

    var id: String { rawValue }

    /// The corner of a wide screen it opens in: that of the button, or of the
    /// menu, that led to it.
    fileprivate var corner: UnitPoint {
        switch self {
        case .settings, .sleep, .equalizer: return .topTrailing
        case .audio, .subtitles: return .bottomLeading
        case .aspect: return .bottomTrailing
        case .playlist: return .trailing
        }
    }

    fileprivate var width: CGFloat { self == .aspect ? 220 : 348 }
}

private struct ClosePlayerPanelKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct CardStandsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Takes the open card away, for content that is done with it.
    var closePlayerPanel: () -> Void {
        get { self[ClosePlayerPanelKey.self] }
        set { self[ClosePlayerPanelKey.self] = newValue }
    }

    /// The card stands on the bottom of the screen, and so grows upwards.
    fileprivate var cardStands: Bool {
        get { self[CardStandsKey.self] }
        set { self[CardStandsKey.self] = newValue }
    }
}

/// Puts a card over the picture, no taller than what is in it: across the foot of
/// a tall screen, in a corner of a wide one. A tap beside it closes it, so it has
/// no handle and no close button.
///
/// Drawn in the player rather than presented. A sheet covers the picture the
/// setting is about, and ignores the quarter turn the iPad's rotate button gives
/// the player.
struct PlayerPanelHost<Content: View>: View {
    let kind: PlayerPanelKind
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var shown = false

    var body: some View {
        GeometryReader { geo in
            let tall = geo.size.height > geo.size.width
            let corner: UnitPoint = tall ? .bottom : kind.corner
            let limit = tall ? geo.size.height * 0.48 : geo.size.height - 16

            ZStack {
                // Not to reach the player's own gestures underneath.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityElement()
                    .accessibilityLabel("Close")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { close() }

                if kind == .subtitles { sample(on: geo.size, tall: tall, limit: limit) }

                content()
                    .foregroundStyle(PanuraTheme.onSurface)
                    .tint(PanuraTheme.accent)
                    .frame(width: tall ? min(480, geo.size.width - 24) : kind.width)
                    .popupSurface(GlassShape.round(20))
                    // Its own taps: one between two rows does not close it.
                    .contentShape(GlassShape.round(20))
                    .onTapGesture {}
                    .frame(maxHeight: limit, alignment: Alignment(corner))
                    .scaleEffect(shown ? 1 : 0.94, anchor: corner)
                    .opacity(shown ? 1 : 0)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: Alignment(corner))
            }
            .environment(\.cardStands, corner.y == 1)
            .environment(\.closePlayerPanel, close)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
    }

    /// How the choices look, in the part of the screen the card leaves free.
    /// Lifted beside a card, because a line the engine drew into the held picture
    /// stays there.
    private func sample(on screen: CGSize, tall: Bool, limit: CGFloat) -> some View {
        SubtitleOverlay(text: "This is how your subtitles will look", lift: tall ? 0 : 40)
            .frame(
                width: tall ? screen.width : max(0, screen.width - kind.width - 24),
                height: tall ? max(0, screen.height - limit - 16) : screen.height
            )
            .frame(width: screen.width, height: screen.height, alignment: tall ? .top : .trailing)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func close() {
        guard shown else { return }
        withAnimation(.easeIn(duration: 0.12)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { onClose() }
    }
}

private extension Alignment {
    init(_ point: UnitPoint) {
        self.init(
            horizontal: point.x == 0 ? .leading : point.x == 1 ? .trailing : .center,
            vertical: point.y == 0 ? .top : point.y == 1 ? .bottom : .center
        )
    }
}

/// What every card is laid out as: a title, what it holds, and its tabs.
///
/// The tabs are at the edge that stays put when one page is taller than the next,
/// so they do not move from under the finger: at the foot of a card that stands
/// on the bottom of the screen, under the title of one that hangs from the top.
struct PlayerCard<Action: View, Content: View>: View {
    let title: String
    /// Set on a page inside the card, such as a list to pick from.
    var onBack: (() -> Void)?
    var tabs: [String] = []
    var tab: Binding<Int> = .constant(0)
    /// Off for a `List`, which scrolls by itself.
    var scrolls = true
    @ViewBuilder let action: Action
    @ViewBuilder let content: Content

    @Environment(\.cardStands) private var stands

    var body: some View {
        VStack(spacing: 0) {
            head
            if !stands { strip.padding(.bottom, 6) }
            if scrolls {
                FittingScroll {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                }
            } else {
                content
            }
            if stands { strip.padding(.top, 8) }
        }
        .padding(.bottom, 10)
    }

    private var head: some View {
        HStack(spacing: 0) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            action
        }
        .frame(minHeight: 46)
        .padding(.leading, onBack == nil ? 16 : 4)
        .padding(.trailing, 16)
    }

    @ViewBuilder
    private var strip: some View {
        if tabs.count > 1, onBack == nil {
            GlassTabs(labels: tabs, selected: tab.wrappedValue) { tab.wrappedValue = $0 }
                .padding(.horizontal, 16)
        }
    }
}

extension PlayerCard where Action == EmptyView {
    init(
        title: String, onBack: (() -> Void)? = nil, tabs: [String] = [], tab: Binding<Int> = .constant(0),
        scrolls: Bool = true, @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title, onBack: onBack, tabs: tabs, tab: tab, scrolls: scrolls, action: { EmptyView() },
            content: content
        )
    }
}

// MARK: - rows

/// A setting that leads to a page of its own, or does something at once.
struct PanelRow: View {
    let title: String
    var value = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Text(value)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .font(.subheadline)
            .padding(.horizontal, 8)
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}

struct PanelSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .font(.subheadline)
            .padding(.horizontal, 8)
            .frame(minHeight: 42)
    }
}

/// One of a few short choices, all in sight.
struct PanelChoice<Value: Hashable>: View {
    let title: String
    let choices: [(label: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            GlassTabs(
                labels: choices.map(\.label),
                selected: choices.firstIndex { $0.value == selection } ?? -1
            ) { selection = choices[$0].value }
                .frame(width: min(200, CGFloat(choices.count) * 62))
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 46)
    }
}

/// An amount. The way back to `standard` shows once it is somewhere else.
struct PanelSlider: View {
    let title: String
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    var standard: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                if let standard, value != standard {
                    ResetButton { value = standard }
                }
                Text(label).monospacedDigit().foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .font(.subheadline)
            .frame(minHeight: 28)
            Slider(
                // Stepped here: iOS 26 draws a tick for each step it is told of.
                value: Binding(
                    get: { Double(value) }, set: { value = Int(($0 / Double(step)).rounded()) * step }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .accessibilityLabel(title)
            .accessibilityValue(label)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
    }
}

/// − value +, for what is found by ear or by eye. Holding a button repeats it.
struct PanelStepper: View {
    let title: String
    let value: String
    let changed: Bool
    let onMinus: () -> Void
    let onPlus: () -> Void
    let onReset: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if changed { ResetButton(action: onReset) }
            RepeatButton(icon: "remove", label: "Less", action: onMinus)
            Text(value)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 74)
            RepeatButton(icon: "add", label: "More", action: onPlus)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
    }
}

private struct ResetButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanuraTheme.accent)
                .frame(width: 32, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reset")
    }
}

private struct RepeatButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        PlayerIcon(icon)
            .frame(width: 44, height: 44)
            .glass(Circle())
            .contentShape(Circle())
            .onLongPressGesture(minimumDuration: 600, maximumDistance: 40) {
            } onPressingChanged: { pressing in
                repeating?.cancel()
                repeating = nil
                guard pressing else { return }
                action()
                repeating = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    while !Task.isCancelled {
                        action()
                        try? await Task.sleep(nanoseconds: 90_000_000)
                    }
                }
            }
            .onDisappear { repeating?.cancel() }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// A page of a card: one of `choices`.
struct PanelPicker: View {
    let choices: [(label: String, value: String)]
    let selected: String
    let onPick: (String) -> Void

    var body: some View {
        ForEach(choices, id: \.value) { choice in
            PanelRadio(title: choice.label, selected: choice.value == selected) { onPick(choice.value) }
        }
    }
}

struct PanelRadio: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RadioMark(on: selected)
                Text(title)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
