import SwiftUI

/// The panels that open over the video, one per subject, as on Android.
enum PlayerPanelKind: String, Identifiable {
    case settings, sleep, equalizer, audio, subtitles, aspect, playlist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .settings: return "Player Settings"
        case .sleep: return "Sleep Timer"
        case .equalizer: return "Equalizer"
        case .audio: return "Select audio track"
        case .subtitles: return "Select subtitle track"
        case .aspect: return "Video zoom"
        case .playlist: return "Now playing"
        }
    }

    /// The playlist is a `List`, which scrolls itself and must for its rows to
    /// be dragged; everything else is put in a scroll view.
    var scrolls: Bool { self != .playlist }

    /// How much of a wide screen it takes. The subtitle panel is narrower, to
    /// leave room for the sample line beside it.
    var sideShare: CGFloat { self == .subtitles ? 0.38 : 0.45 }
}

private struct ClosePlayerPanelKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// Slides the open panel away, for content that is done with it.
    var closePlayerPanel: () -> Void {
        get { self[ClosePlayerPanelKey.self] }
        set { self[ClosePlayerPanelKey.self] = newValue }
    }
}

/// Android's `OverlayView`: a dark panel over 45% of the screen, from the
/// bottom when the screen is tall and from the right when it is wide.
///
/// Drawn in the player rather than presented as a sheet. A sheet comes from the
/// bottom whichever way the phone is held, covers the picture the setting is
/// about, and ignores the quarter turn the iPad's rotate button gives the
/// player; this is part of the same picture and does none of that.
struct PlayerPanelHost<Content: View>: View {
    let kind: PlayerPanelKind
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var shown = false
    @State private var drag: CGFloat = 0

    /// Of a tall screen's height.
    private static var share: CGFloat { 0.45 }
    /// How far it has to be pulled before letting go closes it.
    private static var dismissDistance: CGFloat { 56 }
    private static var space: String { "player-panel" }

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width > geo.size.height
            let insets = geo.safeAreaInsets
            // Measured against the whole screen, then given up again where the
            // ground runs under the home indicator or the camera.
            let extent = side
                ? (geo.size.width + insets.leading + insets.trailing) * kind.sideShare
                : (geo.size.height + insets.top + insets.bottom) * Self.share
            let inner = max(0, extent - (side ? insets.trailing : insets.bottom))
            let away = shown ? max(0, drag) : extent

            ZStack(alignment: side ? .trailing : .bottom) {
                // Tapping the picture closes the panel, and must not also reach
                // the player's own gestures underneath.
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityElement()
                    .accessibilityLabel("Close panel")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { close() }

                if kind == .subtitles {
                    // How the choices look, in the part of the screen the panel
                    // leaves free. Lifted when the panel is at the side, because
                    // a line the engine drew into the held picture stays there.
                    SubtitleOverlay(text: "This is how your subtitles will look", lift: side ? 40 : 0)
                        .frame(
                            width: side ? geo.size.width - inner : geo.size.width,
                            height: side ? geo.size.height : geo.size.height - inner
                        )
                        .frame(
                            width: geo.size.width, height: geo.size.height,
                            alignment: side ? .leading : .top
                        )
                        .opacity(shown ? 1 : 0)
                        .accessibilityHidden(true)
                }

                panel(side: side)
                    .frame(width: side ? inner : geo.size.width, height: side ? geo.size.height : inner)
                    .background(
                        ground(side: side)
                            .ignoresSafeArea(edges: side ? [.vertical, .trailing] : [.horizontal, .bottom])
                    )
                    .offset(x: side ? away : 0, y: side ? 0 : away)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: side ? .trailing : .bottom)
            .coordinateSpace(name: Self.space)
            .environment(\.closePlayerPanel, close)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { shown = true } }
    }

    private func panel(side: Bool) -> some View {
        let layout = side
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            Capsule()
                .fill(Color.white.opacity(0.4))
                .frame(width: side ? 4 : 32, height: side ? 32 : 4)
                .padding(side ? .horizontal : .vertical, 10)
                .frame(maxWidth: side ? nil : .infinity, maxHeight: side ? .infinity : nil)
                .contentShape(Rectangle())
                .gesture(pull(side: side))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text(kind.title)
                    .font(.title2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, side ? 8 : 24)
                    .padding(.trailing, 24)
                    .padding(.top, side ? 24 : 6)
                    .padding(.bottom, 14)
                    .contentShape(Rectangle())
                    .gesture(pull(side: side))
                    .accessibilityAddTraits(.isHeader)

                if kind.scrolls {
                    ScrollView {
                        content()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, side ? 8 : 24)
                            .padding(.trailing, 24)
                            .padding(.bottom, 24)
                    }
                } else {
                    content()
                        .padding(.leading, side ? 0 : 8)
                        .padding(.trailing, 8)
                }
            }
        }
        .foregroundStyle(.white)
        .tint(PanuraTheme.accent)
    }

    private func ground(side: Bool) -> some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 16,
            bottomLeadingRadius: side ? 16 : 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: side ? 0 : 16
        )
        .fill(Color(hex: 0x1C1B1F))
    }

    private func pull(side: Bool) -> some Gesture {
        // Measured in the screen's space, not the panel's: the panel moves with
        // the finger, and its own space would move with it.
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { drag = side ? $0.translation.width : $0.translation.height }
            .onEnded { value in
                let moved = side ? value.translation.width : value.translation.height
                if moved > Self.dismissDistance {
                    close()
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { drag = 0 }
                }
            }
    }

    private func close() {
        guard shown else { return }
        withAnimation(.easeIn(duration: 0.2)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onClose() }
    }
}

// MARK: - Rows

/// A choice in a list, with Android's radio button in front of it.
struct PanelRadio: View {
    let title: String
    let selected: Bool
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? PanuraTheme.accent : Color.white.opacity(0.6), lineWidth: 2)
                    if selected { Circle().fill(PanuraTheme.accent).padding(5) }
                }
                .frame(width: 20, height: 20)
                if let icon { PlayerIcon(icon, size: 22) }
                Text(title)
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A row that does something: opens a file, opens a list.
struct PlayerPanelAction: View {
    let title: String
    var note: String?
    var trailing: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PanelText(title: title, note: note)
                if let trailing {
                    Text(trailing).font(.subheadline.weight(.medium)).foregroundStyle(PanuraTheme.accent)
                }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PanelToggle: View {
    let title: String
    var note: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { PanelText(title: title, note: note) }
            .padding(.vertical, 8)
    }
}

struct PanelText: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.body)
            if let note {
                Text(note).font(.footnote).foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The accent line over a group of settings.
struct PanelHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(PanuraTheme.accent)
            .padding(.top, 14)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.vertical, 10)
    }
}

/// A grid of short choices.
struct PanelChips<Value: Hashable>: View {
    let values: [Value]
    let columns: Int
    let selected: Value?
    var enabled: (Value) -> Bool = { _ in true }
    let label: (Value) -> String
    let action: (Value) -> Void

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns),
            spacing: 8
        ) {
            ForEach(values, id: \.self) { value in
                let on = value == selected
                let usable = enabled(value)
                Button { action(value) } label: {
                    Text(label(value))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .padding(.horizontal, 4)
                        // Dark on amber disappears once both are dimmed.
                        .foregroundStyle(on ? (usable ? PanuraTheme.onAccent : .white) : PanuraTheme.accent)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(PanuraTheme.accent.opacity(usable ? 1 : 0.5))
                            } else {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!usable)
                .opacity(usable ? 1 : 0.5)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// − value +, with a way back to normal. Holding a button repeats it, which is
/// how an offset is actually found.
struct PanelStepper: View {
    var title: String?
    var note: String?
    let value: String
    let canReset: Bool
    let onMinus: () -> Void
    let onPlus: () -> Void
    let onReset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { PanelText(title: title, note: note) }
            HStack(spacing: 8) {
                RepeatButton(icon: "remove", label: "Less", action: onMinus)
                // Gives way in the subtitle panel, which is narrow.
                Text(value)
                    .font(.title3.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(minWidth: 52, maxWidth: 88)
                RepeatButton(icon: "add", label: "More", action: onPlus)
                Spacer(minLength: 0)
                Button(action: onReset) {
                    PlayerIcon("reset").frame(width: 40, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canReset)
                .opacity(canReset ? 1 : 0.35)
                .accessibilityLabel("Reset")
            }
        }
        .padding(.vertical, 8)
    }
}

private struct RepeatButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        PlayerIcon(icon)
            .frame(width: 40, height: 40)
            .background(Color.white.opacity(0.1), in: Circle())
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
