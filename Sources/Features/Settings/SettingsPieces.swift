import SwiftUI

// What every page of Settings is made of. Its header and the bar at its foot are
// drawn around it, not by it.

private struct OpenSettingsKey: EnvironmentKey {
    static let defaultValue: (SettingsScreen) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Goes one page further into Settings.
    var openSettings: (SettingsScreen) -> Void {
        get { self[OpenSettingsKey.self] }
        set { self[OpenSettingsKey.self] = newValue }
    }
}

/// One page's list.
struct SettingsList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content
                FloatingListEnd()
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.immediately)
    }
}

/// Rows that belong together, under what they are about.
struct SettingsSection<Rows: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PanuraTheme.accent)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            GlassGroup { rows }
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A row that opens another page.
struct SettingsPageRow: View {
    @Environment(\.openSettings) private var open
    let screen: SettingsScreen
    let title: String
    let note: String
    let icon: String
    var first = false

    var body: some View {
        GlassGroupRow(icon: icon, title: title, note: note, first: first, action: { open(screen) }) {
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
        }
    }
}

/// A setting with many answers: the one in use, and the rest behind it.
struct SettingsMenuRow<Value: Hashable>: View {
    let icon: String
    let title: String
    var note: String?
    var first = false
    let choices: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        GlassGroupRow(icon: icon, title: title, note: note, first: first) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(choices, id: \.1) { Text($0.0).tag($0.1) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(choices.first { $0.1 == selection }?.0 ?? "")
                        .font(.subheadline)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(PanuraTheme.accent)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(title)
        }
    }
}

/// A setting with a few answers, all of them in sight.
struct SettingsChoiceRow<Value: Hashable>: View {
    let icon: String
    let title: String
    /// What the answer in use means.
    var note: String?
    var first = false
    let choices: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        VStack(spacing: 0) {
            GlassGroupRow(icon: icon, title: title, note: note, first: first)
            GlassTabs(
                labels: choices.map(\.0),
                selected: choices.firstIndex { $0.1 == selection } ?? 0,
                onSelect: { selection = choices[$0].1 }
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }
}
