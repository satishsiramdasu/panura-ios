import SwiftUI

/// A question people arrive with, and what to do about it. Where nothing can be
/// done it says so.
struct HelpEntry {
    let question: String
    let answer: String
}

/// Help is in the app and not on the website: somebody whose casting has just
/// failed may have no working connection to read a web page with.
struct HelpPage: View {
    /// Which question is open; a search in Settings opens one.
    @Binding var open: Int?

    var body: some View {
        ScrollViewReader { scroll in
            SettingsList {
                Text("The things that go wrong most often, and what to do about them.")
                    .font(.subheadline)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .padding(.horizontal, 4)
                VStack(spacing: 8) {
                    ForEach(HelpEntry.all.indices, id: \.self) { index in
                        card(index).id(index)
                    }
                }
                SettingsSection(title: "Still stuck?") {
                    GlassGroupRow(
                        icon: "bubble.left.and.bubble.right", title: "Report a problem",
                        note: "Tell us what happened and we will look at it", first: true,
                        action: { Shell.shared.open(.report) }
                    )
                }
            }
            .onAppear { if let open { scroll.scrollTo(open, anchor: .top) } }
        }
    }

    private func card(_ index: Int) -> some View {
        let entry = HelpEntry.all[index]
        let isOpen = open == index
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open = isOpen ? nil : index }
            } label: {
                HStack(spacing: 12) {
                    Text(entry.question)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PanuraTheme.onSurfaceVariant)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                Text(entry.answer)
                    .font(.footnote)
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .glassCard()
    }
}

extension HelpEntry {
    static let all: [HelpEntry] = [
        HelpEntry(
            question: "How do I send a video to my TV?",
            answer: """
            Open the website from the address bar and play the video. When Panura \
            finds it, a gold button appears at the bottom right. Tap it, then \
            Cast, and pick your television.

            For a video already on this device, open Internal Storage from Home \
            and tap it. If a TV is connected, Panura asks whether to play it here \
            or there.
            """
        ),
        HelpEntry(
            question: "Which TVs can I cast to?",
            answer: """
            Any Android TV running the Panura app, any Chromecast or TV with \
            Chromecast built in, and any other screen with a web browser.

            Panura on Android TV is the best of the three. It runs the same \
            player as this app, so it plays what this app plays — including \
            formats a Chromecast refuses.
            """
        ),
        HelpEntry(
            question: "My TV only has a web browser. Can I cast to it?",
            answer: """
            Yes, and to a laptop or a tablet too. Open cast.panura.app in its \
            browser, then in Panura tap the TV button at the top, Web browser, \
            and type the code the screen shows. Press OK or tap once on the \
            screen when it asks: browsers want that before they play sound.

            The arrow keys on a TV remote seek and change the volume, and OK \
            pauses. Everything is on your phone as well.

            Keep Panura open and your phone unlocked while it plays, because the \
            video passes through it. Some older TV browsers cannot play every \
            video.
            """
        ),
        HelpEntry(
            question: "My TV does not appear in the list",
            answer: """
            Both devices must be on the same Wi-Fi network. This is the usual \
            cause: a phone on mobile data, or on a guest network that keeps \
            devices apart.

            Panura also needs permission to find devices on your local network. \
            If you declined that prompt, turn it back on in iOS Settings → \
            Panura → Local Network.

            Some routers block the discovery that finding a TV depends on — \
            often an "AP isolation" or "client isolation" setting.
            """
        ),
        HelpEntry(
            question: "The picture on my TV is noise or broken lines",
            answer: """
            That is almost always Dolby Vision. iPhones record in it, and many \
            televisions accept the video and then decode it wrongly — the file \
            is fine, which is why the same clip looks right on the phone.

            Panura spots this before sending and converts a standard copy first. \
            If your television handles Dolby Vision properly, choose "Send \
            original" while it is converting and Panura will remember that for \
            that TV.
            """
        ),
        HelpEntry(
            question: "Why does a video from my phone stop or buffer on the TV?",
            answer: """
            A television cannot open a file that only exists on your phone, so \
            the phone serves it — which means the phone has to stay on the \
            network and awake for as long as it plays. Locking it or leaving \
            Wi-Fi ends the video.

            A video from a website is different: there the TV usually fetches \
            it directly, and the phone is only the remote control. A web \
            browser is the exception, and gets everything through the phone.
            """
        ),
        HelpEntry(
            question: "Panura is not finding any video on a page",
            answer: """
            Press the site's own play button first. Many pages request nothing \
            at all until you do, so there is nothing to find before that.

            Check that Find videos is on for this site — it is in the page \
            options, the menu button in the address bar, and it sets one site at \
            a time.

            Some pages only work with the desktop version; try Desktop site in \
            the same place. If it still finds nothing, report the page — the \
            rules that handle stubborn sites are updated without an app update.
            """
        ),
        HelpEntry(
            question: "A page looks broken or will not load",
            answer: """
            Turn Hide distractions off for that site in the page options and \
            reload. It works by refusing requests, and a few sites refuse to \
            render when one of theirs is refused.

            It is per site, so switching it off for one page leaves every other \
            page as it was.
            """
        ),
        HelpEntry(
            question: "A video was found but will not play",
            answer: """
            Try the other videos behind the gold button — a page often offers \
            several, and they are not equally alive.

            Some sites hand out links that work only for the device that asked \
            for them, so one that played this morning can be dead by evening. \
            Reloading the page gets a fresh one.

            If it plays in the browser but not in the player, report the page. \
            That particular mismatch is usually something we can fix from our end.
            """
        ),
        HelpEntry(
            question: "Can I line up several videos?",
            answer: """
            Yes. When something is already playing on the TV, casting another \
            offers to add it to the queue instead of replacing it, and Panura \
            starts the next one by itself when one ends.

            In Internal Storage you can select several at once and send the lot. \
            The queue lives on the phone, so you can reorder or remove things \
            while the TV is playing.
            """
        ),
        HelpEntry(
            question: "Can I control the TV from my phone?",
            answer: """
            Yes. While something is casting, a card sits above the bottom bar — \
            tap it for play, pause, seeking and volume.

            Panura on Android TV reports the most back: position, audio tracks \
            and subtitles. A Chromecast reports less, so that screen shows only \
            what it can honestly control.
            """
        ),
        HelpEntry(
            question: "Why can I not skip forward in some videos?",
            answer: """
            Live streams have nothing to skip to — that is what live means.

            For anything else, seeking depends on the site allowing it. Some \
            hand out single-use links that stop working the moment you jump.
            """
        ),
        HelpEntry(
            question: "Can I save a video to watch offline?",
            answer: """
            Yes, where the site allows it. Tap the gold button, then Save, and \
            pick a quality. Saved Videos opens from the arrow in the address bar \
            and shows what is finished and what is still coming.

            Some sites hand out links that expire. If a video says its link has \
            expired, open the page again and save it once more — it continues \
            from where it stopped.

            Save only what you have the right to keep.
            """
        ),
        HelpEntry(
            question: "What can I add with Add source?",
            answer: """
            Places your videos come from: an M3U or Xtream playlist, a file \
            server, or a media server on your own network. Each one gets its own \
            tile on Home.

            Panura plays what a source offers. It supplies no channels, films or \
            subscriptions of its own, and it cannot help with an account bought \
            somewhere else.
            """
        ),
        HelpEntry(
            question: "How do I browse without leaving a trace?",
            answer: """
            Tap the glasses at the end of the address bar on Home. Nothing is \
            written to history, and cookies last only as long as the session \
            does.

            To clear what is already there: Settings → Web Browser → Clear \
            browsing history.
            """
        ),
        HelpEntry(
            question: "What leaves my phone?",
            answer: """
            Browsing stays on the device — history, shortcuts and what you were \
            watching are never uploaded.

            Panura sends anonymous crash reports and basic usage analytics, and \
            fetches its detection rules from Panura's own server. Casting to a \
            TV happens on your own network; pairing with a web browser asks \
            cast.panura.app for the code.

            The full detail is in the privacy policy, in Settings → About.
            """
        ),
    ]
}
