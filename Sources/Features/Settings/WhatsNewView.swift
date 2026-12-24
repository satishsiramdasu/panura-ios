import SwiftUI

/// The version history, from the same `version.json` the update check reads and
/// not from the build: whatever the site is serving.
struct WhatsNewView: View {
    @ObservedObject private var versions = VersionStore.shared

    var body: some View {
        SettingsList {
            if versions.updateAvailable, VersionStore.storeLinkReady, let latest = versions.ios?.versionName {
                SettingsSection(footer: "You are on \(VersionStore.installedVersionName).") {
                    GlassGroupRow(
                        icon: "arrow.up.forward.app", title: "Update to \(latest)", note: "Open the App Store",
                        first: true, action: { UIApplication.shared.open(VersionStore.storeURL) }
                    )
                }
            }
            ForEach(versions.ios?.changelog ?? []) { release($0) }
            if versions.ios?.changelog.isEmpty ?? true {
                HStack(spacing: 10) {
                    if versions.isLoading { ProgressView() }
                    Text(
                        versions.isLoading
                            ? "Loading release notes…"
                            : "Release notes couldn't be loaded. Check your connection and try again."
                    )
                    .font(.subheadline)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
                .padding(.horizontal, 4)
                .padding(.top, 12)
            }
        }
        .task { await versions.load() }
        .refreshable { await versions.load(force: true) }
    }

    private func release(_ release: VersionStore.Release) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(release.versionName).font(.headline)
                // So the list says where you are as well as what changed.
                if release.versionName == VersionStore.installedVersionName {
                    Text("Installed")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PanuraTheme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PanuraTheme.accentSoft, in: Capsule())
                }
                Spacer()
                if !release.date.isEmpty {
                    Text(release.displayDate).font(.caption).foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            ForEach(release.notes, id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(PanuraTheme.onSurfaceVariant)
                    Text(note).fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard()
    }
}
