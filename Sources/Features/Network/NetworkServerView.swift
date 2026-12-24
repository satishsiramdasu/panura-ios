import SwiftUI

/// What is inside one file server: a folder at a time, under the way to it.
///
/// There is no "connect" step, because there is nothing to confirm: opening a
/// server is listing it.
struct NetworkServerView: View {
    @ObservedObject private var browser = NetworkBrowser.shared
    @State private var query = ""

    private var shown: [NetworkBrowser.Entry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return browser.entries }
        return browser.entries.filter { $0.name.range(of: text, options: .caseInsensitive) != nil }
    }

    var body: some View {
        FloatingPage {
            VStack(spacing: 0) {
                head
                list
            }
        } bar: {
            FloatingControls(home: browser.levels.count <= 1, onBack: up) {
                FloatingField(text: $query, prompt: "Search this folder")
            } end: {
                FloatingSeat {
                    FloatingBarButton(icon: "arrow.clockwise", label: "Refresh") { browser.refresh() }
                }
            }
        }
        // It was a search of the folder it was in.
        .onChange(of: browser.levels) { _ in query = "" }
    }

    private func up() {
        if browser.levels.count > 1 { browser.up() } else { browser.close() }
    }

    /// The way here. It scrolls rather than wraps: a path four folders into a
    /// share is longer than a phone is wide.
    private var head: some View {
        HStack(spacing: 8) {
            if browser.levels.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(browser.levels) { level in crumb(level) }
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
            Text(shown.isEmpty ? "" : shown.count == 1 ? "1 item" : "\(shown.count) items")
                .font(.footnote)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .fixedSize()
        }
        .frame(height: 40)
        .padding(.leading, 8)
        .padding(.trailing, 16)
    }

    @ViewBuilder
    private func crumb(_ level: NetworkBrowser.Level) -> some View {
        let last = level == browser.levels.last
        if level != browser.levels.first {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
        }
        Button { browser.go(to: level) } label: {
            Text(level.name)
                .font(.footnote.weight(last ? .bold : .regular))
                .foregroundStyle(last ? PanuraTheme.accent : PanuraTheme.onSurfaceVariant)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(last)
    }

    @ViewBuilder
    private var list: some View {
        if browser.entries.isEmpty, browser.isLoading {
            LoadingNote(text: "Reading the folder…")
        } else if let failure = browser.failure, browser.entries.isEmpty {
            EmptyNote(icon: "folder.badge.questionmark", title: "Could not open that", text: failure)
        } else if browser.entries.isEmpty {
            EmptyNote(
                icon: "folder", title: "Nothing to play here",
                text: "This folder has no videos in it. Folders and playable files are all this list shows."
            )
        } else if shown.isEmpty {
            EmptyNote(
                icon: "magnifyingglass", title: "Nothing by that name",
                text: "Only this folder is searched, not the ones inside it."
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(shown) { entry in
                        Button { open(entry) } label: { row(entry) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                FloatingListEnd()
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func row(_ entry: NetworkBrowser.Entry) -> some View {
        HStack(spacing: 14) {
            Image(systemName: entry.isDirectory ? "folder" : "play.rectangle")
                .font(.system(size: 18))
                .foregroundStyle(entry.isDirectory ? PanuraTheme.onSurfaceVariant : PanuraTheme.accent)
                .frame(width: 24)
            Text(entry.name)
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurface)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if entry.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .glassCard()
        .contentShape(GlassShape.card)
    }

    private func open(_ entry: NetworkBrowser.Entry) {
        if entry.isDirectory {
            browser.enter(entry)
        } else {
            ShowQueues.shared.offer(Shows.queue(file: entry, in: browser))
            PlaybackSession.shared.play(NetworkBrowser.item(for: entry))
        }
    }
}
