import SwiftUI

/// The Panura mark at the top-left of every inner page - Downloads, Media
/// Servers, Settings - so each one reads as the same app as the shell header.
struct PageMark: View {
    var body: some View {
        Image("AppLogo")
            .resizable()
            .scaledToFit()
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
    }
}
