import SwiftUI

/// What can be done with the page that is open, and what its site may do.
struct PageOptions: View {
    @Environment(\.closePanel) private var close
    @ObservedObject var model: BrowserModel
    @ObservedObject private var store = BrowsingStore.shared
    @ObservedObject private var sites = SiteSettings.shared
    let onReport: () -> Void
    let onSay: (String) -> Void

    private var host: String? { SiteSettings.key(for: model.currentURL) }
    private var usable: Bool { host != nil }

    var body: some View {
        FloatingPanel(title: host ?? "New tab", note: model.pageTitle) {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 0) {
                    shortcut
                    if let url = model.currentURL {
                        ShareLink(item: url) { cell("square.and.arrow.up", "Share") }
                            .buttonStyle(.plain)
                    }
                    action("trash", "Clear Cache") {
                        model.clearCache()
                        onSay("Cache cleared")
                    }
                    action("ladybug", "Report Page", enabled: usable, onReport)
                }
                HStack(alignment: .top, spacing: 0) {
                    action("arrow.left", "Back", enabled: model.canGoBack) { model.goBack() }
                    action("arrow.right", "Forward", enabled: model.canGoForward) { model.goForward() }
                    action("arrow.clockwise", "Reload") { model.reload() }
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            .padding(.vertical, 4)

            if let host {
                HStack {
                    Text("On this site")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if !sites.isDefault(host: host) {
                        Button("Reset") { reset(host) }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(PanuraTheme.accent)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
                GlassGroup {
                    ForEach(SiteSettings.Control.allCases) { control in
                        GlassSwitchRow(
                            icon: control.icon, title: control.title, note: control.detail,
                            first: control == .adBlock, isOn: value(of: control, host: host)
                        )
                    }
                }
            }
            PanelAction(text: "Browser settings", icon: "slider.horizontal.3", note: "Defaults for every site") {
                close { Shell.shared.open(.settings(.browser)) }
            }
        }
    }

    // MARK: this site

    private func value(of control: SiteSettings.Control, host: String) -> Binding<Bool> {
        Binding(
            get: { sites.value(control, host: host) },
            set: { value in
                let was = sites.value(control, host: host)
                sites.set(control, host: host, to: value)
                apply(control, host: host, was: was)
            }
        )
    }

    /// On the page that is already open. Blocking and the user agent only take
    /// effect as things are fetched, so each of these costs a reload.
    private func apply(_ control: SiteSettings.Control, host: String, was: Bool) {
        let now = sites.value(control, host: host)
        guard now != was else { return }
        switch control {
        case .adBlock: model.applyAdBlock(now)
        case .desktop: model.setDesktopMode(now)
        // Cleared, so the page matches the switch.
        case .detection: if now { model.reload() } else { model.clearFindings() }
        }
    }

    private func reset(_ host: String) {
        let wasBlocking = sites.value(.adBlock, host: host)
        sites.reset(host: host)
        apply(.adBlock, host: host, was: wasBlocking)
        model.setDesktopMode(sites.value(.desktop, host: host))
    }

    // MARK: a shortcut to it

    /// The site and not the page: Watch Later is what keeps a particular page.
    private var root: URL? { model.currentURL.flatMap(SiteTitle.root(of:)) }

    private var shortcut: some View {
        let key = root?.absoluteString ?? ""
        let kept = store.isBookmark(key)
        return Button {
            guard let root else { return }
            if kept { store.removeBookmark(url: key) } else { keep(root) }
            close { onSay(kept ? "Shortcut removed" : "Shortcut added") }
        } label: {
            // The state, not the act: whether it is kept is what this is opened
            // to find out.
            cell(
                kept ? "bookmark.fill" : "bookmark", kept ? "Shortcut added" : "Add shortcut",
                enabled: usable, tint: kept ? PanuraTheme.accent : nil
            )
        }
        .buttonStyle(.plain)
        .disabled(!usable)
    }

    /// Kept at once under the best name known, and named after the site's own
    /// front page when that has answered.
    private func keep(_ root: URL) {
        let key = root.absoluteString
        let path = model.currentURL?.path ?? "/"
        let onRoot = path.isEmpty || path == "/"
        let name = onRoot && !model.pageTitle.isEmpty ? model.pageTitle : root.host ?? key
        store.addBookmark(url: key, title: name)
        Task {
            guard let fetched = await SiteTitle.fetch(root: root), fetched != name, store.isBookmark(key)
            else { return }
            store.updateBookmark(original: key, title: fetched, url: key)
        }
    }

    // MARK: cells

    private func action(
        _ icon: String, _ label: String, enabled: Bool = true, _ action: @escaping () -> Void
    ) -> some View {
        Button { close(action) } label: { cell(icon, label, enabled: enabled) }
            .buttonStyle(.plain)
            .disabled(!enabled)
    }

    private func cell(_ icon: String, _ label: String, enabled: Bool = true, tint: Color? = nil) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 44, height: 44)
                .background((tint ?? .clear).opacity(0.18))
                .buttonGlass(Circle())
            Text(label)
                .font(.caption2)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(tint ?? PanuraTheme.onSurface)
        .opacity(enabled ? 1 : 0.38)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
