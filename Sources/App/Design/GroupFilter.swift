import SwiftUI

/// The last seat in the bar: which group a list is filtered to.
///
/// Named, not a glyph that lights up: a group hides most of what a server has,
/// and somebody who cannot see which one it is thinks the server is empty.
struct GroupSeat: View {
    @Binding var group: String?
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onOpen) {
                Text(group ?? "Groups")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(group == nil ? PanuraTheme.onSurface : PanuraTheme.accent)
                    .lineLimit(1)
                    .frame(maxWidth: 104)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 16)
                    .padding(.trailing, group == nil ? 16 : 0)
                    .frame(height: BarMetrics.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.map { "Change group, \($0)" } ?? "Pick a group")
            if group != nil {
                FieldGlyph(icon: "xmark", label: "Show all groups", tint: PanuraTheme.accent) { group = nil }
                    .padding(.trailing, 4)
            }
        }
        .floatingGlass(Capsule(), tint: group == nil ? nil : PanuraTheme.accent)
    }
}

/// The groups side by side, as many to a line as fit, so that twenty are a
/// glance and not a column.
struct GroupPanel: View {
    let groups: [String: Int]
    @Binding var selection: String?

    /// Above this many there is a search: over their names, not what is in them.
    private static let searchFrom = 20
    /// As many as are laid out at once; a subscription can have three hundred.
    private static let atOnce = 60

    @Environment(\.closePanel) private var close
    @Environment(\.screenEdges) private var edges
    @State private var query = ""
    @State private var showsAll = false

    var body: some View {
        let matching = matches
        let first = showsAll ? matching : Array(matching.prefix(Self.atOnce))
        VStack(spacing: 0) {
            FloatingPanel(title: "Groups") {
                FlowLayout {
                    if query.isEmpty { pill("All", nil, selection == nil) { pick(nil) } }
                    // The one in use is always there to be seen.
                    if let selection, matching.contains(selection), !first.contains(selection) {
                        pill(selection, groups[selection], true) { close(nil) }
                    }
                    ForEach(first, id: \.self) { name in
                        pill(name, groups[name], selection == name) { pick(name) }
                    }
                    if first.count < matching.count {
                        pill("\(matching.count - first.count) more", nil, false) { showsAll = true }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if matching.isEmpty {
                    Text("No group by that name.")
                        .font(.footnote)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                }
            }
            .frame(maxHeight: (edges.size.height > 0 ? edges.size.height : 800) * 0.5)
            if groups.count > Self.searchFrom {
                FloatingField(text: $query, prompt: "Search \(groups.count) groups")
                    .padding([.horizontal, .bottom], 14)
            }
        }
    }

    /// Biggest first: a playlist trails off into groups of one channel each.
    private var matches: [String] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return groups
            .filter { text.isEmpty || $0.key.range(of: text, options: .caseInsensitive) != nil }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map(\.key)
    }

    private func pick(_ name: String?) {
        selection = name
        close(nil)
    }

    private func pill(_ name: String, _ count: Int?, _ chosen: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(name)
                    .font(.subheadline.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? PanuraTheme.accent : PanuraTheme.onSurface)
                if let count {
                    Text(shortCount(count))
                        .font(.caption2)
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(height: 40)
            .background(PanuraTheme.accent.opacity(chosen ? 0.16 : 0))
            .glass(GlassShape.control)
            .contentShape(GlassShape.control)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
