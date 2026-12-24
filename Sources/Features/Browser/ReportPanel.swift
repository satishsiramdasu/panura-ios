import SwiftUI

/// Tells us what went wrong, for the whole app, at the same address as Android.
///
/// With `pageURL` it reports the page you are on and sends that address; without
/// it, it reports the app and says where from.
struct ReportPanel: View {
    /// nil = reporting the app rather than a page.
    var pageURL: String?
    var source: String = "app"
    var onSent: () -> Void = {}

    @Environment(\.closePanel) private var close
    @State private var reason: String = ""
    @State private var details: String = ""

    /// `nonisolated`: the POST runs in a detached task, and a main-actor
    /// constant read from there is a Swift 6 error. Same keyword, same reason,
    /// as `AdManager`'s test unit ids.
    nonisolated private static let endpoint = URL(string: "https://panura-reports.satishsiramdasu.workers.dev")!
    /// A bare reason ("App crash") is not actionable, so app reports have to say
    /// something. Long enough to rule out "asd" without demanding an essay.
    private static let minDetailChars = 10

    // "Video not detected" sits second, not first. At the top of a list it is
    // the answer people reach for when they are unsure, which turns every vague
    // report into a detection bug and buries the real ones. The genuinely most
    // common failure leads instead.
    private static let appReasons = [
        "Playback issue", "Video not detected", "Cast issue", "App crash", "Other",
    ]
    private static let pageReasons = [
        "Page not loading", "Video not detected", "Source error",
        "Wrong video", "Ad issue", "Other",
    ]

    private var reasons: [String] { pageURL == nil ? Self.appReasons : Self.pageReasons }
    /// A page report already names the site, so demanding prose there would only
    /// cost reports.
    private var detailsRequired: Bool { pageURL == nil }
    private var detailsTooShort: Bool {
        detailsRequired && details.trimmingCharacters(in: .whitespacesAndNewlines).count < Self.minDetailChars
    }
    /// Nothing is chosen for you. A pre-selected reason is a guess the form
    /// makes on the reporter's behalf, and it arrives as though they had made
    /// it, so Send waits for a real answer.
    private var incomplete: Bool { reason.isEmpty || detailsTooShort }
    private var host: String? {
        guard let pageURL else { return nil }
        return URL(string: pageURL)?.host ?? pageURL
    }

    var body: some View {
        FloatingPanel(
            title: pageURL == nil ? "Report an issue" : "Report this page",
            // So nobody has to describe which page they meant.
            note: host ?? "Pick what went wrong, then tell us what you saw"
        ) {
            FlowLayout(spacing: 8) {
                ForEach(reasons, id: \.self) { choice in
                    GlassChip(label: choice, selected: reason == choice) { reason = choice }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                TextField(
                    "", text: $details,
                    prompt: Text(
                        pageURL == nil
                            ? "e.g. video won't play on example.com" : "e.g. player opens but stays black"
                    ).foregroundColor(PanuraTheme.onSurfaceVariant),
                    axis: .vertical
                )
                .font(.subheadline)
                .lineLimit(3...5)
                .padding(14)
                .glass(GlassShape.card)
                Text(
                    detailsRequired
                        ? (detailsTooShort
                            ? "Required, a sentence is enough" : "Include the site and what you were doing")
                        : "Optional, but it helps"
                )
                .font(.caption)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .padding(.leading, 4)
            }
            .padding(.top, 4)
            PanelButton(text: "Send report", icon: "paperplane", enabled: !incomplete, action: send)
                .padding(.top, 6)
        }
    }

    private func send() {
        let typed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = typed.isEmpty ? reason : "\(reason): \(typed)"
        let reportURL = pageURL ?? "(app: \(source))"
        // Fire and forget, off the sheet's lifetime: a report that fails to send
        // is not worth blocking a dismissal or explaining — the same call Android
        // makes, with the same silence.
        Task.detached {
            var request = URLRequest(url: Self.endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(
                withJSONObject: ["url": reportURL, "reason": full.replacingOccurrences(of: "\n", with: " ")]
            )
            _ = try? await URLSession.shared.data(for: request)
        }
        close(onSent)
    }
}
