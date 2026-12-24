import SwiftUI

/// A line that says what just happened and goes away by itself.
private struct Toast: ViewModifier {
    @Binding var message: String?
    let foot: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(PanuraTheme.onSurface)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .floatingGlass(GlassShape.round(18))
                        .padding(.horizontal, 24)
                        .padding(.bottom, foot)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                        .onAppear { UIAccessibility.post(notification: .announcement, argument: message) }
                }
            }
            .animation(.easeOut(duration: 0.2), value: message)
            .task(id: message) {
                guard message != nil else { return }
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                if !Task.isCancelled { message = nil }
            }
    }
}

extension View {
    /// `foot` keeps it clear of what stands at the bottom.
    func toast(_ message: Binding<String?>, foot: CGFloat = 16) -> some View {
        modifier(Toast(message: message, foot: foot))
    }
}
