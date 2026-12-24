import SwiftUI

/// The version, the two pages every store asks for, and what a bug report needs
/// to be answerable.
struct AboutView: View {
    @ObservedObject private var versions = VersionStore.shared
    @State private var checked = false
    /// Bumped to re-read `AdManager.diagnostics`, which is a snapshot and so
    /// changes nothing SwiftUI watches.
    @State private var adStateTick = 0

    private var appVersion: String {
        let name = VersionStore.installedVersionName
        let code = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(name) (\(code))"
    }

    private var share: URL {
        VersionStore.storeLinkReady ? VersionStore.storeURL : URL(string: "https://panura.app")!
    }

    var body: some View {
        SettingsList {
            appCard
            adState
            SettingsSection(title: "Version") {
                GlassGroupRow(
                    icon: versions.updateAvailable ? "arrow.down.circle.fill" : "arrow.down.circle",
                    title: versions.isLoading ? "Checking…" : "Check for updates", note: updateNote,
                    first: true, enabled: !versions.isLoading, action: check
                )
                if versions.updateAvailable, VersionStore.storeLinkReady, let latest = versions.ios?.versionName {
                    GlassGroupRow(
                        icon: "arrow.up.forward.app", title: "Update to \(latest)", note: "Open the App Store",
                        action: { UIApplication.shared.open(VersionStore.storeURL) }
                    )
                }
                SettingsPageRow(
                    screen: .whatsNew, title: "What's New", note: "Every release and what it changed",
                    icon: "sparkles"
                )
            }
            SettingsSection(title: "Links") {
                link("Privacy policy", "What Panura collects, and what it does not", "hand.raised", "privacy", first: true)
                link("Terms of use", "What the app may be used for", "doc.text", "terms")
                ShareLink(item: share, message: Text("Panura — browse, play & cast web videos.")) {
                    GlassGroupRow(icon: "square.and.arrow.up", title: "Share Panura", note: "Send the app to someone")
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPress())
            }
            SettingsSection(title: "Device info") {
                VStack(spacing: 10) {
                    fact("App version", appVersion)
                    fact("iOS version", UIDevice.current.systemVersion)
                    fact("Device", UIDevice.current.model)
                    fact("Model", Self.hardwareModel)
                }
                .padding(14)
            }
        }
        .task { await versions.load() }
    }

    private func check() {
        Task {
            await versions.load(force: true)
            checked = true
        }
    }

    private var updateNote: String {
        if versions.updateAvailable, let latest = versions.ios?.versionName {
            return "Version \(latest) is available"
        }
        return checked ? "You're on the latest version" : "Ask the server what the newest build is"
    }

    private func link(
        _ title: String, _ note: String, _ icon: String, _ path: String, first: Bool = false
    ) -> some View {
        GlassGroupRow(icon: icon, title: title, note: note, first: first, action: {
            UIApplication.shared.open(URL(string: "https://panura.app/\(path)")!)
        })
    }

    private var appCard: some View {
        HStack(spacing: 16) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("Panura Player").font(.title3.weight(.bold))
                Text(appVersion).font(.footnote).foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassCard()
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(PanuraTheme.onSurfaceVariant)
            Spacer(minLength: 0)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }

    /// The ad gates, while the app is serving test units.
    ///
    /// **It takes itself away.** The condition is `adsUseTestUnits`, the flag
    /// that must be false in any build that is submitted, so this is in exactly
    /// the builds being tested and not in the one that ships. Not behind
    /// `#if DEBUG`: TestFlight builds are Release builds, and there is no console
    /// on them.
    @ViewBuilder
    private var adState: some View {
        if FeatureFlags.adsEnabled, FeatureFlags.adsUseTestUnits {
            SettingsSection(
                title: "Ad state",
                footer: "Test units only: this section is not in a released build. An ad needs every line above it to be in order: the SDK ready, an ad loaded, a gap that has run out, and a session that is not the first."
            ) {
                VStack(spacing: 10) {
                    ForEach(AdManager.shared.diagnostics) { fact($0.id, $0.value) }
                }
                .padding(14)
                .id(adStateTick)
                // The gaps are minutes long, too long in front of placements that
                // each need checking; a reinstall turns ads off for a session.
                GlassGroupRow(icon: "clock.arrow.circlepath", title: "Reset every clock", action: {
                    AdPolicy.reset()
                    ServerRefresh.forgetAll()
                    adStateTick += 1
                })
            }
        }
    }

    /// "iPhone15,3" — the identifier a crash report is filed under, which
    /// `UIDevice.model` ("iPhone") does not give.
    private static var hardwareModel: String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return machine.isEmpty ? "Unknown" : machine
    }
}

/// The ways to reach somebody.
struct SupportView: View {
    private static let email = "strapps@proton.me"

    var body: some View {
        SettingsList {
            SettingsSection(
                footer: "A report is most useful with the site's address and what you saw."
            ) {
                GlassGroupRow(
                    icon: "ladybug", title: "Report an issue",
                    note: "Tell us what went wrong; it reaches the same place as a page report",
                    first: true, action: { Shell.shared.open(.report) }
                )
                GlassGroupRow(
                    icon: "envelope", title: "Send an email",
                    note: "\(Self.email)\nWe usually answer within 1–2 business days",
                    action: { UIApplication.shared.open(URL(string: "mailto:\(Self.email)")!) }
                )
            }
        }
    }
}

/// `ShareLink` cannot carry two items of different types, and the share sheet
/// wants both the URL and a line of text.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
