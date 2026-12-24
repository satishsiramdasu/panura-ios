import SwiftUI

/// What a page says where its list would be.
struct EmptyNote: View {
    let icon: String
    let title: String
    let text: String
    var action: String?
    var onAction: () -> Void = {}

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .frame(width: 76, height: 76)
                .glass(GlassShape.round(24))
                .padding(.bottom, 6)
            Text(title)
                .font(.headline)
                .foregroundStyle(PanuraTheme.onSurface)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
            if let action {
                PanelButton(text: action, action: onAction)
                    .frame(maxWidth: 260)
                    .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 320)
        .padding(.horizontal, 28)
        .padding(.bottom, BarMetrics.space)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A list on its way.
struct LoadingNote: View {
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(text)
                .font(.footnote)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
        }
        .padding(.bottom, BarMetrics.space)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Its views side by side, as many to a line as fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = lay(subviews, in: proposal.width ?? .infinity)
        return CGSize(
            width: proposal.width ?? rows.map(\.width).max() ?? 0,
            height: rows.last.map { $0.y + $0.height } ?? 0
        )
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for row in lay(subviews, in: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                let width = min(size.width, bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: bounds.minY + row.y),
                    proposal: ProposedViewSize(width: width, height: size.height)
                )
                x += width + spacing
            }
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
        var y: CGFloat = 0
    }

    private func lay(_ subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let wide = min(size.width, width)
            if !row.items.isEmpty, row.width + spacing + wide > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + wide
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// 940, 2.4k, 18k: a panel's film list runs to five figures, and "12,480" would
/// push the word beside it off its own tab.
func shortCount(_ count: Int) -> String {
    switch count {
    case ..<1_000: return "\(count)"
    case ..<10_000:
        let tenths = count / 100
        return tenths % 10 == 0 ? "\(tenths / 10)k" : "\(tenths / 10).\(tenths % 10)k"
    default: return "\(count / 1_000)k"
    }
}
