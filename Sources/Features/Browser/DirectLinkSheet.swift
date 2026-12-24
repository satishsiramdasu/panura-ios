import SwiftUI

/// A tapped link to a video file: its name, what a look at it found, and the
/// found sheet's three actions. No address: it is long and says nothing.
struct DirectLinkSheet: View {
    let offer: BrowserModel.DirectLinkOffer
    let saving: VideoSaving
    let onPlay: (ExtractedVideo) -> Void
    let onCast: (ExtractedVideo) -> Void
    let onSave: (ExtractedVideo) -> Void
    let onClose: () -> Void

    private var gone: Bool {
        if case .gone = offer.state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "film")
                    .font(.system(size: 20))
                    .foregroundStyle(PanuraTheme.accent)
                    .frame(width: 52, height: 52)
                    .glass(GlassShape.card)
                VStack(alignment: .leading, spacing: 3) {
                    Text(offer.video.fileLabel.removingPercentEncoding ?? offer.video.fileLabel)
                        .font(.headline)
                        .lineLimit(3)
                    state
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if case .ready(let details) = offer.state { facts(details) }
            if gone {
                PanelButton(text: "Close", action: onClose)
            } else {
                VideoActions(
                    onPlay: { onPlay(offer.video) }, onCast: { onCast(offer.video) }, onSave: { onSave(offer.video) }
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(300), .medium])
        .glassSheet()
        .saveOptionsPanel(saving)
    }

    @ViewBuilder
    private var state: some View {
        switch offer.state {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking the link…")
            }
            .font(.footnote)
            .foregroundStyle(PanuraTheme.onSurfaceVariant)
        case .ready:
            EmptyView()
        case .gone:
            Text("No longer available")
                .font(.footnote.weight(.medium))
                .foregroundStyle(PanuraTheme.error)
        }
    }

    /// Only what the look found: a missing fact leaves its cell out, not blank.
    @ViewBuilder
    private func facts(_ details: DirectLinkProbe.Details) -> some View {
        let cells: [(name: String, value: String)] = [
            ("Type", details.kind),
            ("Size", details.size ?? ""),
            ("Length", details.duration ?? ""),
            ("Picture", details.resolution ?? ""),
        ].filter { !$0.value.isEmpty }
        if !cells.isEmpty {
            LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                alignment: .leading, spacing: 14
            ) {
                ForEach(cells, id: \.name) { cell in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cell.name).font(.caption).foregroundStyle(PanuraTheme.onSurfaceVariant)
                        Text(cell.value).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                }
            }
            .padding(14)
            .glassCard()
        }
    }
}
