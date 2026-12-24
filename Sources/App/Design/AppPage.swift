import SwiftUI

/// The line at the top of Home and of every page: the mark and a name, the TV
/// button, one more seat.
struct AppHeader<End: View>: View {
    let title: String
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: 8) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.weight(.bold))
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.leading, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            GlassRow {
                CastToolbarButton().buttonGlass(Circle())
                end
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: AppHeaderMetrics.height)
    }
}

enum AppHeaderMetrics {
    static let height: CGFloat = 60
}

/// A round seat in the header, beside the TV button.
struct HeaderButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { HeaderGlyph(icon: icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

/// The face of a `HeaderButton`, for a seat that is a menu.
struct HeaderGlyph: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(PanuraTheme.onSurface)
            .frame(width: 44, height: 44)
            .buttonGlass(Circle())
            .contentShape(Circle())
    }
}

/// One thing a page adds to the menu, about what it is showing.
struct PageOption: Identifiable {
    let title: String
    let icon: String
    var danger = false
    let action: () -> Void

    var id: String { title }
}

/// The app's menu, in the header of Home and of every page: what the page adds
/// first, then the rest of the app.
struct AppMenu: View {
    var options: [PageOption] = []
    /// Home's has the few things that are about the app itself too.
    var onHome = false

    var body: some View {
        Menu {
            if !options.isEmpty {
                Section {
                    ForEach(options) { option in
                        Button(role: option.danger ? .destructive : nil, action: option.action) {
                            Label(option.title, systemImage: option.icon)
                        }
                    }
                }
            }
            Section {
                item("Watch history", "clock.arrow.circlepath") { Shell.shared.open(.library(.history)) }
                item("Watch later", "clock") { Shell.shared.open(.library(.later)) }
            }
            Section {
                item("Settings", "gearshape") { Shell.shared.open(.settings(nil)) }
                item("Help", "questionmark.circle") { Shell.shared.open(.help) }
                item("Report a problem", "exclamationmark.bubble") { Shell.shared.open(.report) }
            }
            if onHome {
                Section {
                    if VersionStore.storeLinkReady {
                        item("Rate Panura", "star") { UIApplication.shared.open(VersionStore.storeURL) }
                    }
                    ShareLink(
                        item: VersionStore.storeLinkReady
                            ? VersionStore.storeURL : URL(string: "https://panura.app")!,
                        message: Text("Panura — browse, play & cast web videos.")
                    ) { Label("Share Panura", systemImage: "square.and.arrow.up") }
                    item("About", "info.circle") { Shell.shared.open(.settings(.about)) }
                }
            }
        } label: {
            HeaderGlyph(icon: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Menu")
    }

    private func item(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon) }
    }
}

/// A full-screen page over the app: Saved Videos, Direct Links, Library.
///
/// On Home's background and under Home's header, so opening one changes what is
/// listed and nothing else: it is simply there, with no movement of its own. Its
/// Home button closes it.
struct InnerPage<Content: View, End: View>: View {
    let title: String
    @ViewBuilder var end: End
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            AppHeader(title: title) { end }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .holdsTouches()
        .pageBackdrop()
    }
}

extension InnerPage where End == AppMenu {
    init(title: String, options: [PageOption] = [], @ViewBuilder content: () -> Content) {
        self.init(title: title, end: { AppMenu(options: options) }, content: content)
    }
}

/// The name over a group of cards, and what can be done to all of them.
struct SectionTitle: View {
    let title: String
    var action: String?
    var icon: String?
    var onAction: () -> Void = {}

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(PanuraTheme.onSurface)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let action {
                Button(action: onAction) {
                    HStack(spacing: 4) {
                        if let icon {
                            Image(systemName: icon)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        }
                        Text(action)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(PanuraTheme.onSurface)
                        if icon == nil {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glass(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 30)
        .padding(.horizontal, 16)
    }
}
