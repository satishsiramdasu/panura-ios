import SwiftUI

/// Whether the TV panel or the cast page is open, for the whole app. The shell
/// draws both, over every page.
@MainActor
final class CastPicker: ObservableObject {
    static let shared = CastPicker()
    @Published var isShowing = false
    @Published var controlsOpen = false
    /// The code from a scanned QR, for the panel to open with.
    @Published var webCode: String?
    private init() {}

    /// `panura://cast/482913`. The code is only filled in: connecting stays a
    /// tap, or any web page could point this phone at a screen of its own.
    func offer(_ url: URL) {
        guard let code = WebReceiver.code(from: url) else { return }
        webCode = code
        open()
    }

    func open() { isShowing = true }

    func openControls() {
        isShowing = false
        controlsOpen = true
    }
}

/// Choosing the screen to play on, for every button that casts. Once one is
/// linked it says so, and the cast page opens when something plays.
struct CastPanel: View {
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var flow = CastFlow.shared
    @ObservedObject private var picker = CastPicker.shared
    /// Open at the browser when a code came with a link, or when one is already
    /// being waited for.
    @State private var inBrowser = CastPicker.shared.webCode != nil
        || PanuraCastManager.shared.target == .web && !PanuraCastManager.shared.isTVConnected

    private var connected: Bool { cast.isConnected || panura.isTVConnected }

    var body: some View {
        FloatingPanel(title: title, note: note, onBack: !connected && inBrowser ? back : nil) {
            if connected {
                ConnectedScreen()
            } else if inBrowser {
                BrowserStep(code: picker.webCode ?? "")
                    // A link that arrived with the panel already up.
                    .id(picker.webCode)
            } else {
                Screens { inBrowser = true }
            }
        }
        .onChange(of: picker.webCode) { if $0 != nil { inBrowser = true } }
        // Disconnecting leads back to every screen, not to the step this one came by.
        .onChange(of: connected) { if $0 { inBrowser = false } }
        .onDisappear {
            cast.stopDiscovery()
            picker.webCode = nil
            panura.abandonWebIfUnused()
        }
    }

    private var title: String {
        if connected { return "Connected" }
        return inBrowser ? "Web browser" : "Play on TV"
    }

    private var note: String? {
        guard !connected, !inBrowser, !flow.queue.isEmpty else { return nil }
        return flow.queue.count == 1
            ? "Choose a screen for the video in your queue"
            : "Choose a screen for the \(flow.queue.count) videos in your queue"
    }

    private func back() {
        panura.abandonWebIfUnused()
        picker.webCode = nil
        inBrowser = false
    }
}

// MARK: - every screen

/// Panura's own app first, then what answers on the Wi-Fi, then what needs typing.
private struct Screens: View {
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    let onBrowser: () -> Void
    /// A TV that is on answers within seconds. After this the panel says there is
    /// none, and goes on listening.
    private static let patience: UInt64 = 10_000_000_000
    @State private var searching = true
    @State private var search = 0

    /// This phone can be found and no TV has answered yet.
    private var waiting: Bool { panura.isAdvertising }

    var body: some View {
        ScreenRow(
            name: "Panura TV app",
            hint: waiting
                ? "Open Panura on your TV, on this Wi-Fi"
                : "For Android TV, Google TV and Fire TV. Plays everything.",
            selected: true,
            action: { waiting ? panura.stop() : panura.start() },
            mark: { PanuraMark() }
        ) {
            if waiting {
                ProgressView().controlSize(.small)
                RowGlyph(icon: "xmark", label: "Stop waiting") { panura.stop() }
            } else {
                Chevron()
            }
        }
        if let error = panura.lastError { ErrorLine(text: error) }

        HStack {
            Text("On your Wi-Fi")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            // The same place either way, so nothing moves as a search ends.
            ZStack {
                if searching {
                    ProgressView().controlSize(.small)
                } else {
                    RowGlyph(icon: "arrow.clockwise", label: "Scan again") { search += 1 }
                }
            }
            .frame(width: 40, height: 40)
        }
        .padding(.leading, 4)
        .task(id: search) {
            cast.stopDiscovery()
            searching = true
            cast.startDiscovery()
            try? await Task.sleep(nanoseconds: Self.patience)
            if !Task.isCancelled { searching = false }
        }

        ForEach(cast.devices.filter { isLast($0) } + cast.devices.filter { !isLast($0) }) { device in
            let busy = cast.connecting == device.id
            ScreenRow(
                name: device.name,
                hint: busy ? "Connecting…" : isLast(device) ? "Chromecast · Last used" : "Chromecast",
                enabled: cast.connecting == nil || busy,
                // The row that is trying gives up on it.
                action: { busy ? cast.cancelConnect() : cast.connect(device) },
                mark: { ChromecastMark().frame(width: 20, height: 20).modifier(MarkGround()) }
            ) {
                if busy { ProgressView().controlSize(.small).padding(.trailing, 6) } else { Chevron() }
            }
        }
        if let failure = cast.connectFailure { ErrorLine(text: failure) }

        if cast.devices.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(searching ? "Looking for TVs…" : "No TVs found").font(.subheadline)
                Text(searching
                    ? "Chromecast, Google TV and Android TV"
                    : "Turn the TV on and check it is on this Wi-Fi")
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .padding(.horizontal, 4)
            // A refused Local Network permission looks exactly like an empty
            // network, and iOS asks only once: scanning again would find nothing
            // for ever.
            if !searching {
                PanelAction(
                    text: "Check Local Network", icon: "gearshape",
                    note: "It has to be on for Panura in Settings", action: openSettings
                )
            }
        }

        Text("Not listed?")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 4)
            .padding(.top, 8)
        ScreenRow(
            name: "Web browser", hint: "Any TV, laptop or tablet",
            action: onBrowser, mark: { ScreenMark(icon: "globe") }
        ) { Chevron() }
    }

    private func isLast(_ device: CastManager.CastDevice) -> Bool { device.id == cast.lastDevice }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - a web browser

/// Any screen with a browser: the ones used before, then a code for a new one.
private struct BrowserStep: View {
    @ObservedObject private var panura = PanuraCastManager.shared
    @State var code: String
    @FocusState private var typing: Bool

    /// The screen on its way here, once the site has sent it.
    private var coming: WebScreen? {
        panura.webLink.expectingOpen ? panura.webLink.expecting : nil
    }
    private var busy: Bool { panura.webLink.busy || coming != nil }

    var body: some View {
        ForEach(panura.webScreens) { screen in
            let expected = panura.webLink.expecting?.id == screen.id
            let arriving = expected && panura.webLink.expectingOpen
            ScreenRow(
                name: screen.name,
                hint: arriving ? "Connecting…" : expected ? "Open \(WebReceiver.host) on it" : "Used before",
                enabled: !arriving,
                action: { panura.callScreen(screen) },
                mark: { ScreenMark(icon: "globe") }
            ) {
                if arriving { ProgressView().controlSize(.small) }
                RowGlyph(icon: "xmark", label: "Forget \(screen.name)") { panura.forgetScreen(screen) }
            }
        }

        (Text("Open ")
            + Text(WebReceiver.host).foregroundColor(PanuraTheme.accent).fontWeight(.semibold)
            + Text(" in the browser of a TV, laptop or tablet on this Wi-Fi. Then type the code it shows."))
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)

        CodeField(code: $code, focus: $typing) {
            // The last digit is the whole of it. A code that came with a link
            // waits for the button: whoever made the link chose it.
            if typing { connect() }
        }
        if let error = panura.webLink.error { ErrorLine(text: error) }

        PanelButton(
            text: coming.map { "Waiting for \($0.name)" } ?? (panura.webLink.busy ? "Connecting…" : "Connect"),
            enabled: code.count == CodeField.length && !busy, busy: busy, action: connect
        )
        VStack(alignment: .leading, spacing: 6) {
            if let address = panura.webLink.address {
                Text("Site won't open there? Type \(Text(address).bold()) in its address bar instead.")
            }
            Text("Keep Panura open while the video plays. It passes through this \(Self.device).")
        }
        .font(.caption)
        .foregroundStyle(PanuraTheme.onSurfaceVariant)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        // Up before the code is typed: a screen may come by the address instead.
        .onAppear {
            panura.openWeb()
            if panura.webScreens.isEmpty, code.isEmpty { typing = true }
        }
    }

    private static var device: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    private func connect() {
        guard code.count == CodeField.length, !busy else { return }
        typing = false
        panura.joinScreen(code: code)
    }
}

/// Six boxes, one digit in each, as the screen shows them.
private struct CodeField: View {
    static let length = 6
    @Binding var code: String
    var focus: FocusState<Bool>.Binding
    let onDone: () -> Void

    var body: some View {
        ZStack {
            // It has to be there to be typed in, but the boxes say what is in it.
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focus)
                .tint(.clear)
                .foregroundColor(.clear)
                .accessibilityLabel("Code on the screen")
            HStack(spacing: 8) {
                ForEach(0..<Self.length, id: \.self) { at in
                    let digits = Array(code)
                    Text(at < digits.count ? String(digits[at]) : "")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .glass(GlassShape.control)
                        .overlay {
                            if at == digits.count {
                                GlassShape.control.strokeBorder(PanuraTheme.accent, lineWidth: 1.5)
                            }
                        }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = true }
            .accessibilityHidden(true)
        }
        .onChange(of: code) { typed in
            // The number pad types the region's own digits.
            let digits = String(
                typed.compactMap(\.wholeNumberValue).map(String.init).joined().prefix(Self.length)
            )
            if digits != typed {
                code = digits
            } else if digits.count == Self.length {
                onDone()
            }
        }
    }
}

// MARK: - linked

/// Linked: what to, and what is waiting to play on it.
private struct ConnectedScreen: View {
    @Environment(\.closePanel) private var close
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var flow = CastFlow.shared

    private var playing: Bool { panura.isCasting || cast.isCasting }
    private var isWeb: Bool { panura.isTVConnected && panura.target == .web }

    var body: some View {
        ScreenRow(name: name, hint: hint, selected: true, mark: {
            if panura.isTVConnected, !isWeb { PanuraMark() } else if isWeb { ScreenMark(icon: "globe") } else {
                CastMark(connected: true).frame(width: 20, height: 20).modifier(MarkGround())
            }
        }) { EmptyView() }
        if playing {
            PanelButton(text: "Open controls", icon: "slider.horizontal.3") {
                close { CastPicker.shared.openControls() }
            }
        } else if !flow.queue.isEmpty {
            PanelButton(text: "Play queue", icon: "play.fill") {
                close {
                    flow.advance()
                    CastPicker.shared.openControls()
                }
            }
            // It keeps a margin of its own for the full-width remote.
            CastQueueInline().padding(.horizontal, -18)
        }
        Button {
            if cast.isConnected { cast.endSession() }
            if panura.isTVConnected || panura.isAdvertising { panura.stop() }
        } label: {
            Text("Disconnect")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PanuraTheme.error)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .glassCard()
                .contentShape(GlassShape.card)
        }
        .buttonStyle(.plain)
    }

    private var name: String {
        guard panura.isTVConnected else { return cast.connectedDeviceName ?? "Chromecast" }
        if !panura.connectedTVName.isEmpty { return panura.connectedTVName }
        return isWeb ? "Web browser" : "Panura TV"
    }

    private var hint: String {
        if panura.needsTap { return "Press OK, click or tap on it to start" }
        guard playing else { return "Ready. Play a video and it opens there" }
        let title = panura.isCasting ? panura.streamTitle : cast.castingTitle ?? ""
        return title.isEmpty ? "Playing" : "Playing \(title)"
    }
}

// MARK: - pieces

/// One screen: its mark, its name, what it is, and what is happening with it.
private struct ScreenRow<Mark: View, End: View>: View {
    let name: String
    let hint: String
    var selected = false
    var enabled = true
    var action: (() -> Void)?
    @ViewBuilder var mark: Mark
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: 0) {
            if let action {
                Button(action: action) { label }
                    .buttonStyle(.plain)
                    .disabled(!enabled)
            } else {
                label
            }
            end
        }
        .padding(.trailing, 8)
        .glassCard(selected: selected)
    }

    private var label: some View {
        HStack(spacing: 12) {
            mark
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.weight(.medium)).lineLimit(1)
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(PanuraTheme.onSurface)
        .padding(.leading, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
    }
}

private struct PanuraMark: View {
    var body: some View {
        Image("AppLogo").resizable().scaledToFit().frame(width: 38, height: 38)
    }
}

private struct ScreenMark: View {
    let icon: String

    var body: some View {
        Image(systemName: icon).font(.system(size: 18)).modifier(MarkGround())
    }
}

private struct MarkGround: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(PanuraTheme.accent)
            .frame(width: 38, height: 38)
            .glass(Circle())
    }
}

private struct RowGlyph: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        FieldGlyph(icon: icon, label: label, action: action)
    }
}

private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(PanuraTheme.onSurfaceVariant.opacity(0.6))
            .padding(.trailing, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ErrorLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 14))
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(PanuraTheme.error)
        .padding(.horizontal, 4)
    }
}
