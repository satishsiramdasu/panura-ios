import SwiftUI
import GoogleCast

/// Material's `connected_tv` (sharp), drawn: a TV on a stand with the cast
/// waves inside its lower-left corner.
///
/// The app's one cast icon, in every place casting appears — header, detection
/// bar, sheet, picker, device rows — and the same mark Android uses
/// (`PanuraIcons.ConnectedTv`), so a screenshot from either phone shows the
/// same button. It is drawn rather than borrowed because SF Symbols has no cast
/// glyph and the Cast SDK's button hides itself when no device is around, which
/// is exactly when the user needs to see it.
///
/// It says both things a TV icon alone cannot: this is a television, and
/// something is being sent to it. `connected` lights the screen.
struct CastMark: View {
    var connected = false
    /// Stroke weight at the 24pt reference size; scales with the frame.
    var weight: CGFloat = 2

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 24
            let line = weight * u
            // Sharp, as in the sharp variant — square corners throughout.
            let screen = CGRect(x: 1 * u, y: 3 * u, width: 22 * u, height: 16 * u)
            let inner = screen.insetBy(dx: line, dy: line)
            // The waves start from the inside of the lower-left corner.
            let corner = CGPoint(x: inner.minX + 2 * u, y: inner.maxY - 2 * u)

            ZStack(alignment: .topLeading) {
                if connected {
                    Rectangle()
                        .frame(width: inner.width, height: inner.height)
                        .opacity(0.28)
                        .offset(x: inner.minX, y: inner.minY)
                }

                Rectangle()
                    .strokeBorder(style: StrokeStyle(lineWidth: line))
                    .frame(width: screen.width, height: screen.height)
                    .offset(x: screen.minX, y: screen.minY)

                // The stand, which is what makes this a television rather than
                // a window.
                Rectangle()
                    .frame(width: 8 * u, height: line)
                    .offset(x: 8 * u, y: screen.maxY)

                // Innermost wave: solid, as in the original.
                Path { path in
                    path.move(to: corner)
                    path.addArc(
                        center: corner, radius: 3 * u,
                        startAngle: .degrees(-90), endAngle: .degrees(0),
                        clockwise: false
                    )
                    path.closeSubpath()
                }

                ForEach([CGFloat(5.2), CGFloat(8.2)], id: \.self) { radius in
                    Path { path in
                        path.addArc(
                            center: corner, radius: radius * u,
                            startAngle: .degrees(-90), endAngle: .degrees(0),
                            clockwise: false
                        )
                    }
                    .stroke(style: StrokeStyle(lineWidth: line, lineCap: .butt))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Material's `cast`, drawn to its own geometry — the Chromecast glyph itself.
///
/// Not the same mark as ``CastMark``, and the difference is the point.
/// ``CastMark`` is `connected_tv`: square corners, a stand, waves *inside* a
/// closed screen. It is the app's own cast button, matched deliberately to
/// Android's `PanuraIcons.ConnectedTv` so a screenshot from either phone shows
/// the same control. This one is the icon Google publishes for Chromecast:
/// rounded corners, no stand, and the lower-left corner of the frame left open
/// with the waves standing in the gap.
///
/// So it is used for Chromecast device rows and nothing else. A row naming
/// someone's Chromecast should carry the mark printed on the box, while the
/// button that starts casting stays ours.
///
/// Transcribed from the 24dp path rather than approximated with strokes: the
/// outline is a filled shape of varying implied weight, and stroking a rounded
/// rectangle with two spans missing does not reproduce it.
struct ChromecastMark: View {
    var connected = false

    /// Scales a 24dp coordinate.
    ///
    /// A static method, not a local `func`: a `@ViewBuilder` closure rejects a
    /// declaration outright, and a static one also captures nothing from the
    /// escaping `GeometryReader` closure it is called inside.
    private static func p(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat) -> CGPoint {
        CGPoint(x: x * u, y: y * u)
    }

    var body: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height) / 24

            Path { path in
                // The frame: an open rounded rectangle. The left edge stops at
                // y=8 and the bottom edge at x=14, which is the gap the waves
                // occupy.
                path.move(to: Self.p(21, 3, u))
                path.addLine(to: Self.p(3, 3, u))
                path.addCurve(to: Self.p(1, 5, u), control1: Self.p(1.9, 3, u), control2: Self.p(1, 3.9, u))
                path.addLine(to: Self.p(1, 8, u))
                path.addLine(to: Self.p(3, 8, u))
                path.addLine(to: Self.p(3, 5, u))
                path.addLine(to: Self.p(21, 5, u))
                path.addLine(to: Self.p(21, 19, u))
                path.addLine(to: Self.p(14, 19, u))
                path.addLine(to: Self.p(14, 21, u))
                path.addLine(to: Self.p(21, 21, u))
                path.addCurve(to: Self.p(23, 19, u), control1: Self.p(22.1, 21, u), control2: Self.p(23, 20.1, u))
                path.addLine(to: Self.p(23, 5, u))
                path.addCurve(to: Self.p(21, 3, u), control1: Self.p(23, 3.9, u), control2: Self.p(22.1, 3, u))
                path.closeSubpath()

                // Innermost wave: a solid corner, as in the original.
                path.move(to: Self.p(1, 18, u))
                path.addLine(to: Self.p(1, 21, u))
                path.addLine(to: Self.p(4, 21, u))
                path.addCurve(to: Self.p(1, 18, u), control1: Self.p(4, 19.34, u), control2: Self.p(2.66, 18, u))
                path.closeSubpath()

                path.move(to: Self.p(1, 14, u))
                path.addLine(to: Self.p(1, 16, u))
                path.addCurve(to: Self.p(6, 21, u), control1: Self.p(3.76, 16, u), control2: Self.p(6, 18.24, u))
                path.addLine(to: Self.p(8, 21, u))
                path.addCurve(to: Self.p(1, 14, u), control1: Self.p(8, 17.13, u), control2: Self.p(4.87, 14, u))
                path.closeSubpath()

                path.move(to: Self.p(1, 10, u))
                path.addLine(to: Self.p(1, 12, u))
                path.addCurve(to: Self.p(10, 21, u), control1: Self.p(5.97, 12, u), control2: Self.p(10, 16.03, u))
                path.addLine(to: Self.p(12, 21, u))
                path.addCurve(to: Self.p(1, 10, u), control1: Self.p(12, 14.92, u), control2: Self.p(7.07, 10, u))
                path.closeSubpath()
            }
            .overlay(alignment: .topLeading) {
                // `cast_connected` fills the screen and leaves the waves alone.
                if connected {
                    Rectangle()
                        .frame(width: 14 * u, height: 10 * u)
                        .offset(x: 5 * u, y: 7 * u)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The app's cast control, top-right on every screen — the same slot and the
/// same job as Android's toolbar cast icon.
///
/// Deliberately not the SDK's `GCKUICastButton`: that one knows about Chromecast
/// and nothing else, so on a phone linked to a Panura TV it showed "not
/// connected" while a cast was running — and it hides itself entirely when no
/// Cast device is around. This reflects whichever path is up and opens the
/// screen that can act on it — the controls when something is actually playing,
/// the picker when nothing is.
struct CastToolbarButton: View {
    @EnvironmentObject private var cast: CastManager
    @ObservedObject private var panura = PanuraCastManager.shared

    private var connected: Bool { cast.isConnected || panura.isTVConnected }
    /// Something is on the TV right now, so the remote is the useful screen.
    private var playing: Bool { panura.isCasting }

    var body: some View {
        Button {
            if playing { CastPicker.shared.openControls() } else { CastPicker.shared.open() }
        } label: {
            CastMark(connected: connected)
                .frame(width: 23, height: 23)
                .foregroundStyle(connected ? PanuraTheme.accent : PanuraTheme.onSurface)
                // Says "trying", without a second glyph: the phone is
                // discoverable but no TV has answered yet.
                .opacity(!connected && panura.isAdvertising ? 0.55 : 1)
        }
        .accessibilityLabel(connected ? "Playing on TV — open controls" : "Play on TV")
    }
}

/// The cast screen.
///
/// Ported from Android's rebuilt cast dialog. The two paths are not equivalent
/// and the screen says so up front — Panura Cast plays anything this app can
/// play, because the TV is running the same player, while Chromecast is limited
/// to what the receiver's own pipeline accepts. Offering them as an
/// undifferentiated list of devices hid the single most useful fact about the
/// choice.
///
/// The SDK's own dialog is gone: it was a sheet, a screen, a button and then a
/// dialog to reach a device this card can name itself.
///
/// It looks for televisions as soon as it is up, and stops when it closes: the
/// list is what somebody opened this for.
/// **Centred, not anchored to the cast mark.** It used to hang off that mark
/// with an arrow, like the browser's site panel — and the two are not the same
/// kind of thing. The site panel is *about* the button it hangs from: it says
/// what this site is allowed to do, and the arrow is what ties the two
/// together. Choosing a television is about the room you are in, has nothing
/// to do with which corner of the screen the mark occupies, and is the
/// longest-lived thing in the app that is not a screen — a scan, a list
/// filling in, sometimes a conversion. Pinned to a corner it read as a menu
/// that had got stuck.
///
/// It also stops being 360 points wide against the right edge on an iPad,
/// which is where an anchored panel lands when its button sits in a bar that
/// spans a tablet.
struct CastDevicesView: View {
    @EnvironmentObject private var cast: CastManager
    @ObservedObject private var panura = PanuraCastManager.shared
    @ObservedObject private var flow = CastFlow.shared
    /// A television that is on answers within seconds. After this long the
    /// panel says there is none, and goes on listening.
    private static let patience: UInt64 = 10_000_000_000
    @State private var searching = true
    @State private var search = 0
    private var connected: Bool { cast.isConnected || panura.isTVConnected }

    @ObservedObject private var picker = CastPicker.shared
    /// The web browser row, opened. From the start when a code came with a
    /// link, or when a screen is already being waited for.
    @State private var webOpen = CastPicker.shared.webCode != nil
        || PanuraCastManager.shared.target == .web
    @State private var code = CastPicker.shared.webCode ?? ""
    @FocusState private var typingCode: Bool
    @State private var contentHeight: CGFloat?

    /// One card, one screen.
    ///
    /// There used to be a second step — pick Chromecast, then look at a list —
    /// and it was a screen to say one thing. Both ways of reaching a television
    /// are here together, which is also the honest shape of the question: they
    /// are two devices to choose between, not two modes to enter.
    ///
    /// It hugs its content deliberately. Sized to fill, it became a full sheet
    /// with an empty half, which read as a screen that had failed to load
    /// something.
    var body: some View {
        VStack(spacing: 0) {
            header
            // Scrolls only when it has to: opened up, with a keyboard under it,
            // it is taller than a small phone. Held to its own height otherwise,
            // because a scroll view takes all it is offered.
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if cast.isConnected || panura.isTVConnected {
                            connectedBody
                        } else {
                            pickerBody
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { contentHeight = geo.size.height }
                            .onChange(of: geo.size.height) { contentHeight = $0 }
                    })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: contentHeight ?? .infinity)
                .onChange(of: webOpen) { open in
                    if open { reveal(Self.webSection, in: scroller, at: .top) }
                }
                .onChange(of: typingCode) { typing in
                    if typing { reveal(Self.connectButton, in: scroller, at: .bottom) }
                }
                .onAppear {
                    if webOpen { reveal(Self.webSection, in: scroller, at: .top) }
                }
            }
        }
        .task(id: "\(search) \(connected)") {
            cast.stopDiscovery()
            guard !connected else { return }
            searching = true
            cast.startDiscovery()
            try? await Task.sleep(nanoseconds: Self.patience)
            if !Task.isCancelled { searching = false }
        }
        // A link that arrived with the panel already up.
        .onChange(of: picker.webCode) { arrived in
            guard let arrived else { return }
            code = arrived
            webOpen = true
        }
        // No width, no background, no corners: whatever presents this owns all
        // three. `CastPanelOverlay` is a centred dialog and supplies them; it
        // was a popover before, which did the same.
        // Whatever the way out — dismissing, connecting — the scan ends with the
        // screen. An idle scan costs battery and the SDK will not stop one on
        // its own.
        .onDisappear {
            cast.stopDiscovery()
            picker.webCode = nil
            panura.abandonWebIfUnused()
        }
    }

    private static let webSection = "web"
    private static let connectButton = "connect"

    /// After the layout it is meant to scroll to has settled: the row has just
    /// opened, or the keyboard is on its way up.
    private func reveal(_ id: String, in scroller: ScrollViewProxy, at anchor: UnitPoint) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.easeOut(duration: 0.2)) { scroller.scrollTo(id, anchor: anchor) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CastMark(connected: cast.isConnected || panura.isTVConnected)
                .frame(width: 22, height: 22)
                .foregroundStyle(PanuraTheme.accent)
                .frame(width: 40, height: 40)
                .background(
                    PanuraTheme.accent.opacity(0.16),
                    in: RoundedRectangle(cornerRadius: 11)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(connected ? "Connected" : "Cast to TV")
                    .font(.headline)
                if !connected, !flow.queue.isEmpty {
                    Text(flow.queue.count == 1
                        ? "Choose a screen for the video in your queue"
                        : "Choose a screen for the \(flow.queue.count) videos in your queue")
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    // MARK: the choice

    private var pickerBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionLabel("RECOMMENDED", icon: "star.fill")

            deviceCard(
                title: "Panura on Android TV",
                subtitle: panuraSubtitle,
                busy: panura.isAdvertising,
                icon: { Image("AppLogo").resizable().scaledToFit() }
            ) {
                // Tapping it makes this phone findable. No second screen: the
                // row itself becomes the status, because "waiting for your TV"
                // is the only thing that screen ever said.
                webOpen = false
                if panura.isAdvertising { panura.stop() } else { panura.start() }
            }

            if let error = panura.lastError {
                notice(error, tone: .warn)
                wideButton("Open Panura's settings", icon: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                notice(
                    panura.isAdvertising
                        ? "Open Panura on your TV — it will find this phone on the same Wi-Fi."
                        : "Plays anything this app plays: every format, subtitles, and the full remote.",
                    tone: .good
                )
            }

            sectionLabel("NETWORK DEVICES", icon: "wifi")

            if cast.devices.isEmpty {
                scanStatus
                if !searching {
                    wideButton("Scan again", icon: "arrow.clockwise") { search += 1 }
                    // A refused Local Network permission is indistinguishable
                    // from an empty network: iOS gives no API to read the
                    // setting, and it shows the alert once per install - so
                    // scanning again after a refusal can only ever find
                    // nothing, forever, with no hint why. The way out has to be
                    // offered here or it does not exist.
                    wideButton("Open Panura's settings", icon: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            } else {
                ForEach(cast.devices.filter { isLast($0) } + cast.devices.filter { !isLast($0) }) { device in
                    deviceCard(
                        title: device.name,
                        subtitle: chromecastSubtitle(device),
                        busy: cast.connecting == device.id,
                        // The Chromecast's own mark, not ours: this row names
                        // someone's device, and the glyph beside it should be
                        // the one printed on the box.
                        icon: { ChromecastMark() }
                    ) {
                        // Tapping the row that is trying gives up on it.
                        if cast.connecting == device.id { cast.cancelConnect() } else { cast.connect(device) }
                    }
                    .disabled(cast.connecting != nil && cast.connecting != device.id)
                }
                if let failure = cast.connectFailure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !searching {
                    wideButton("Scan again", icon: "arrow.clockwise") { search += 1 }
                }
            }

            sectionLabel("ANY OTHER SCREEN", icon: "globe").id(Self.webSection)

            if webOpen {
                webBody
            } else {
                deviceCard(
                    title: "Web browser",
                    subtitle: "Any TV, laptop or tablet",
                    icon: { Image(systemName: "globe").font(.system(size: 20)) }
                ) { webOpen = true }
            }

            notice(
                "Both devices must be on the same Wi-Fi, and Local Network must be on in Settings \u{203A} Panura.",
                tone: .warn
            )
        }
    }

    // MARK: a web browser

    /// The screens used before, then a code for a new one. The phone's own
    /// address is the way in when a screen cannot open the site.
    private var webBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(panura.webScreens) { screen in
                let expected = panura.webLink.expecting?.id == screen.id
                HStack(spacing: 4) {
                    deviceCard(
                        title: screen.name,
                        subtitle: expected && !panura.webLink.expectingOpen
                            ? "Open \(WebReceiver.host) on it" : "Used before",
                        busy: expected && panura.webLink.expectingOpen,
                        icon: { Image(systemName: "globe").font(.system(size: 20)) }
                    ) { panura.callScreen(screen) }
                    Button { panura.forgetScreen(screen) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PanuraTheme.onSurfaceVariant)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Forget \(screen.name)")
                }
            }

            step(1, "Open \(WebReceiver.host) on the screen",
                 "In the browser of a TV, laptop or tablet on the same Wi-Fi.")
            step(2, "Type the code it shows", "Next time it connects without one.")

            TextField("6-digit code", text: $code)
                .keyboardType(.numberPad)
                .focused($typingCode)
                .font(.title3.weight(.semibold).monospacedDigit())
                .padding(.horizontal, 14)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: 12).fill(PanuraTheme.surfaceContainerHighest)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(
                            typingCode ? PanuraTheme.accent : PanuraTheme.outlineVariant, lineWidth: 1
                        )
                )
                .onChange(of: code) { typed in
                    // The number pad types the region's own digits.
                    let digits = String(typed.compactMap(\.wholeNumberValue).map(String.init).joined().prefix(6))
                    guard digits == typed else {
                        code = digits
                        return
                    }
                    // That keyboard has no Go key, so the last digit is one. A
                    // code that came with a link still waits for the button.
                    if typingCode, digits.count == 6 { connectToCode() }
                }

            if let error = panura.webLink.error { notice(error, tone: .warn) }

            Button(action: connectToCode) {
                HStack(spacing: 10) {
                    if connecting { ProgressView().controlSize(.small) }
                    Text(arriving.map { "Waiting for \($0.name)" } ?? "Connect")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(canConnect ? PanuraTheme.onAccent : PanuraTheme.onSurfaceVariant)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(canConnect ? PanuraTheme.accent : PanuraTheme.surfaceContainerHighest)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canConnect)
            .id(Self.connectButton)

            if let address = panura.webLink.address {
                Text("Site won't open there? Type \(Text(address).bold()) in its address bar instead.")
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Said here and not only once it is playing: a phone put away after
            // pressing play is the ordinary thing to do with every other TV.
            notice("Keep Panura open on this phone while the video plays. It passes through here.", tone: .good)
        }
        // Up before any code is typed: a screen may come by the address instead.
        .onAppear { panura.openWeb() }
    }

    /// The screen on its way here, once the site has sent it.
    private var arriving: WebScreen? {
        panura.webLink.expectingOpen ? panura.webLink.expecting : nil
    }
    private var connecting: Bool { panura.webLink.busy || arriving != nil }
    private var canConnect: Bool { code.count == 6 && !connecting }

    private func connectToCode() {
        typingCode = false
        guard canConnect else { return }
        panura.joinScreen(code: code)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundStyle(PanuraTheme.accent)
                .frame(width: 24, height: 24)
                .background(PanuraTheme.accent.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var panuraSubtitle: String {
        if panura.isAdvertising {
            return PanuraCastServer.localIPv4().map { "Waiting for your TV · " + $0 }
                ?? "Waiting for your TV…"
        }
        if panura.isServerRunning, panura.target == .panura {
            // Sockets are up but Bonjour has not published: the TV cannot
            // possibly find us, and "waiting" would point at the TV for a fault
            // that is on this device.
            return "Not discoverable — tap to try again"
        }
        return "Google TV, Android TV and Fire TV"
    }

    private var scanStatus: some View {
        VStack(spacing: 10) {
            if searching {
                // Something to watch while nothing is happening. A scan takes
                // seconds and a still label reads as a screen that has hung.
                ScanPulse()
            } else {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 22))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(height: 54)
            }
            Text(searching ? "Looking for TVs…" : "Nothing found on this network")
                .font(.footnote)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12).fill(PanuraTheme.surfaceContainerHighest)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(PanuraTheme.outlineVariant, lineWidth: 1)
        )
    }

    /// What a Chromecast row says under its name.
    ///
    /// The SDK reports a model that is very often the device's own name back
    /// again — "VU TV", under "VU TV" — which tells nobody anything. The line
    /// is for the protocol, which is the fact that decides what will play.
    private func chromecastSubtitle(_ device: CastManager.CastDevice) -> String {
        let used = isLast(device) ? " · Last used" : ""
        guard let model = device.model, !model.isEmpty,
              model.caseInsensitiveCompare(device.name) != .orderedSame
        else { return "Chromecast" + used }
        return "Chromecast · " + model + used
    }

    private func isLast(_ device: CastManager.CastDevice) -> Bool { device.id == cast.lastDevice }

    // MARK: connected

    private var connectedBody: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Circle().fill(PanuraTheme.success).frame(width: 8, height: 8)
                Text(connectedName).font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            // Same panel, same problem as the device rows: `surfaceVariant` is
            // three levels off `surfaceContainerHigh` behind it, which is no
            // edge at all.
            .background(
                RoundedRectangle(cornerRadius: 12).fill(PanuraTheme.surfaceContainerHighest)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(PanuraTheme.outlineVariant, lineWidth: 1)
            )

            if panura.isCasting, !panura.streamTitle.isEmpty {
                Label(panura.streamTitle, systemImage: "play.fill")
                    .font(.footnote)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if panura.isCasting || cast.isCasting {
                wideButton("Open controls", icon: "slider.horizontal.3") {
                    CastPicker.shared.openControls()
                }
            } else {
                if panura.needsTap || flow.queue.isEmpty {
                    notice(
                        panura.needsTap
                            ? "Press OK, click or tap on the screen to start."
                            : "Ready — play a video to send it over.",
                        tone: .good
                    )
                }
                if !flow.queue.isEmpty {
                    wideButton("Play queue", icon: "play.fill") {
                        flow.advance()
                        CastPicker.shared.openControls()
                    }
                    // It keeps a margin of its own for the full-width remote.
                    CastQueueInline().padding(.horizontal, -22)
                }
            }

            // Disconnect ends whichever path is actually up. It used to call
            // PanuraCast's teardown unconditionally, which does nothing at all
            // to a Cast session — so on a Chromecast the button left the device
            // connected.
            HStack(spacing: 10) {
                Button {
                    if cast.isConnected { cast.endSession() }
                    if panura.isTVConnected || panura.isAdvertising { panura.stop() }
                } label: {
                    Text("Disconnect")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(PanuraTheme.error))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var connectedName: String {
        if panura.isTVConnected {
            if !panura.connectedTVName.isEmpty { return panura.connectedTVName }
            return panura.target == .web ? "Web browser" : "Panura TV"
        }
        return cast.connectedDeviceName ?? "Chromecast"
    }

    // MARK: parts

    private func sectionLabel(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(text).font(.caption2.weight(.semibold)).kerning(0.6)
        }
        .foregroundStyle(PanuraTheme.onSurfaceVariant)
    }

    private func deviceCard<Icon: View>(
        title: String,
        subtitle: String,
        busy: Bool = false,
        @ViewBuilder icon: () -> Icon,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                    .frame(width: 24, height: 24)
                    .foregroundStyle(PanuraTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(
                        PanuraTheme.accent.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            // The panel behind this is `surfaceContainerHigh` (#1E1E1D) and
            // these cards were `surfaceVariant` (#1C1C1A) - three levels apart
            // across all three channels, which is not an edge, it is the same
            // colour twice. Raised to `surfaceContainerHighest` and given a
            // hairline, because on a dark panel a fill alone has to shift a
            // long way before the eye reads a boundary, and shifting it that
            // far would make the rows glow.
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(PanuraTheme.surfaceContainerHighest)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(PanuraTheme.outlineVariant, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    /// Filled rather than outlined.
    ///
    /// Everything on this card is already a rounded rectangle, and giving the
    /// buttons borders too put four competing outlines on one small panel. A
    /// tinted fill separates them from the device rows without adding a line.
    private func wideButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(PanuraTheme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 12).fill(PanuraTheme.accent.opacity(0.14))
            )
        }
        .buttonStyle(.plain)
    }

    private enum Tone { case good, warn }

    /// A tinted note rather than grey footer text, and no border on it either.
    ///
    /// The two things worth saying — what the recommended path is good for, and
    /// the Wi-Fi rule that breaks everything — are the difference between
    /// casting working and not, and footnote grey is where eyes skip.
    private func notice(_ text: String, tone: Tone) -> some View {
        let colour = tone == .good ? PanuraTheme.success : PanuraTheme.tertiary
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone == .good ? "checkmark.circle.fill" : "info.circle.fill")
                .font(.system(size: 12))
            Text(text).font(.caption2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(colour)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(colour.opacity(0.12)))
    }
}

/// Rings going out from an aerial, while the network is being swept.
///
/// Android's cast screen has the same thing, and it earns its place for a
/// reason that is not decoration: discovery takes seconds and answers nothing
/// in the meantime, so a still label reads as a screen that has stopped. A
/// pulse says the phone is still listening.
private struct ScanPulse: View {
    @State private var phase: CGFloat = 0

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                let offset = (phase + CGFloat(ring) / 3).truncatingRemainder(dividingBy: 1)
                Circle()
                    .stroke(PanuraTheme.accent.opacity(0.55 * Double(1 - offset)), lineWidth: 1.5)
                    .frame(width: 22 + offset * 34, height: 22 + offset * 34)
            }
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(PanuraTheme.accent)
        }
        .frame(height: 54)
        .onAppear {
            // One driver for all three rings. Three independent repeating
            // animations drift out of phase with each other within seconds.
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) {
                phase = 1
            }
        }
    }
}

/// Whether the cast panel is open, for the whole app.
///
/// One flag rather than a `@State` on each screen, because the panel is drawn
/// once at the root: the browser, the Videos tab, the Home card and the toolbar
/// mark all open the same thing, and only the root sits above every screen.
@MainActor
final class CastPicker: ObservableObject {
    static let shared = CastPicker()
    @Published var isShowing = false
    /// Whether the cast page is up. The shell draws it, as a layer above every
    /// screen and above nothing else, so anything anywhere opens it from here.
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

    func open() { withAnimation(PanelMetrics.motion) { isShowing = true } }
    func close() { withAnimation(PanelMetrics.motion) { isShowing = false } }

    func openControls() {
        isShowing = false
        controlsOpen = true
    }
}

/// The cast panel, hanging from the mark that opens it.
///
/// Drawn at the root rather than by each screen, because the mark is in every
/// header and the panel has to cover whatever is under it. `PanelScaffold` owns
/// the geometry — below the bar, tight to the right edge, arrow under the mark.
struct CastPanelOverlay: View {
    @ObservedObject private var picker = CastPicker.shared

    var body: some View {
        if picker.isShowing {
            ZStack {
                // Tapping away is the same as closing, which is what people
                // expect of anything that dims the screen behind it.
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { picker.close() }

                CastDevicesView()
                    .environmentObject(CastManager.shared)
                    // **The surface the popover used to own.** This view was
                    // written as popover content and says so — no width, no
                    // background, no corners, because all three came from the
                    // thing presenting it. Turning it into a centred dialog
                    // took that away and left the list floating on the dim,
                    // which is the transparent background it shipped with.
                    // Same surface and radius as `ClearDataDialog`, so the
                    // app's two dialogs are one shape.
                    .background(
                        PanuraTheme.surfaceContainerHigh,
                        in: RoundedRectangle(cornerRadius: 20)
                    )
                    .frame(maxWidth: 360)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    // Grows from its own middle. The panel's old transition
                    // grew out of the corner it was pinned to, which is the
                    // right motion for something anchored and the wrong one
                    // for something centred.
                    .transition(
                        .scale(scale: 0.94, anchor: .center).combined(with: .opacity)
                    )
            }
            .transition(.opacity)
            .zIndex(50)
        }
    }
}

/// The cast card on Home.
///
/// Casting was reachable only from the mark in a header — a 23-point glyph that
/// says nothing about what it does until you already know. It is one of the two
/// things this app is for, so Home states it: what it is, which television is
/// connected, and a button that starts the search.
///
/// One card for both paths on purpose. Which of Panura Cast and Chromecast is
/// in use is a detail of how the video gets there, and `CastDevicesView` is
/// where that choice is made and explained. Here there is only a television.
struct CastHomeCard: View {
    @ObservedObject private var cast = CastManager.shared
    @ObservedObject private var panura = PanuraCastManager.shared

    private var connected: Bool { cast.isConnected || panura.isTVConnected }
    private var casting: Bool { cast.isCasting || panura.isCasting }

    private var deviceName: String? {
        if panura.isTVConnected, !panura.connectedTVName.isEmpty { return panura.connectedTVName }
        return cast.connectedDeviceName
    }

    private var title: String {
        guard connected else { return "Cast to TV" }
        return deviceName ?? "Connected"
    }

    private var subtitle: String {
        if casting {
            let playing = panura.isCasting ? panura.streamTitle : (cast.castingTitle ?? "")
            return playing.isEmpty ? "Playing" : playing
        }
        if connected { return "Connected — play a video to send it over" }
        // Named, because the difference decides what will actually play, and
        // the picker is where it is explained properly.
        return "Android TV, Chromecast or any web browser"
    }

    /// Controls once something is on the TV; otherwise the picker, which is
    /// also where a connected-but-idle session is switched or dropped.
    private var action: String { casting ? "Controls" : (connected ? "Change" : "Find device") }

    var body: some View {
        Button {
            if casting { CastPicker.shared.openControls() } else { CastPicker.shared.open() }
        } label: {
            HStack(spacing: 12) {
                CastMark(connected: connected)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(connected ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                    .frame(width: 42, height: 42)
                    .background(PanuraTheme.accentSoft, in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(action)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PanuraTheme.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PanuraTheme.accent, in: Capsule())
            }
            .padding(12)
            .background(PanuraTheme.surfaceVariant, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(connected ? "Casting to \(title)" : "Cast to TV")
    }
}
