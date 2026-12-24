import SwiftUI

/// Said once, on Home, before anything has been opened.
private struct WelcomeNotice: ViewModifier {
    @AppStorage("welcome_read") private var read = false
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .floatingPanel(isPresented: $shown, closable: false) {
                FloatingAlert(
                    icon: "hand.wave",
                    title: "Welcome to Panura",
                    text: """
                    Panura finds the videos on pages you open, so you can play them, watch them on \
                    your TV or save them for offline.

                    Apart from the short sample film on panura.app, Panura does not host, own or \
                    provide any content. You choose the sites you open, and you alone are \
                    responsible for having the right to play, cast or save what you find there.
                    """
                ) {
                    AlertButton("I understand", main: true) { read = true }
                }
            }
            .task {
                #if DEBUG
                if ScreenshotMode.isActive, ScreenshotMode.screen != "welcome" { return }
                #endif
                if !read { shown = true }
            }
    }
}

extension View {
    func welcomeNotice() -> some View { modifier(WelcomeNotice()) }
}
