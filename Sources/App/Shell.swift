import SwiftUI

/// What is open: the section in front, and the pages over it.
///
/// Home, the browser, this device's videos and an opened source take turns.
/// Direct Links, Saved Videos, Library and Settings are pages over whichever of
/// them is there, and closing one goes back to it.
@MainActor
final class Shell: ObservableObject {
    static let shared = Shell()

    /// Somewhere the app can be sent from anywhere in it.
    enum Place: Equatable {
        case home, browser, videos, source
        case links, saved
        case library(LibraryTab)
        case settings(SettingsScreen?)
        case help, report, clearData
    }

    /// Settings, at its root or straight at one of its screens.
    struct SettingsRequest: Identifiable, Equatable {
        let id = UUID()
        let screen: SettingsScreen?
    }

    @Published private(set) var section: AppDestination
    @Published private(set) var links = false
    @Published private(set) var saved = false
    @Published var library: LibraryTab?
    @Published private(set) var settings: SettingsRequest?
    @Published var report = false
    @Published var clearData = false
    /// An address on its way to the browser, which clears it.
    @Published var pendingAddress: String?

    private init() {
        #if DEBUG
        if ScreenshotMode.isActive {
            section = ScreenshotMode.section
            return
        }
        #endif
        // Always Home: it offers the page you were reading and the video you
        // were watching, a better start than whichever section was last.
        section = .home
    }

    func open(_ place: Place) {
        switch place {
        case .home: show(.home)
        case .browser: show(.web)
        case .videos: show(.videos)
        case .source: show(.ftp)
        case .links: links = true
        case .saved:
            // It may be asked for from the menu of a page drawn over it.
            library = nil
            settings = nil
            saved = true
            DownloadStore.shared.unseen = false
        case .library(let tab):
            settings = nil
            library = tab
        case .settings(let screen): settings = SettingsRequest(screen: screen)
        case .help: settings = SettingsRequest(screen: .help)
        case .report: report = true
        case .clearData: clearData = true
        }
    }

    func closeLinks() { links = false }
    func closeSaved() { saved = false }
    func closeLibrary() { library = nil }
    func closeSettings() { settings = nil }

    /// Opens `address` in the browser, from wherever this is.
    func browse(_ address: String) {
        pendingAddress = address
        show(.web)
    }

    private func show(_ destination: AppDestination) {
        links = false
        saved = false
        library = nil
        settings = nil
        section = destination
    }

    /// Home instead of the browser. What is open over it stays open.
    func leaveBrowser() {
        if section == .web { section = .home }
    }

    // What a page's first button says: Home where closing it leaves Home in
    // front, Back where something else is under it.

    var homeUnderSection: Bool { section == .home }
    var homeUnderLibrary: Bool { section == .home && !links && !saved }
    var homeUnderSettings: Bool { homeUnderLibrary && library == nil }
}
