import SwiftUI

/// The library's albums, the nearest thing Photos has to folders.
struct AlbumsPanel: View {
    @Environment(\.closePanel) private var close
    @ObservedObject var model: LocalVideosModel
    let onPick: (VideoAlbum?) -> Void

    var body: some View {
        FloatingPanel(title: "Albums") {
            ChoiceRow(title: "All videos", selected: model.album == nil) { close { onPick(nil) } }
            ForEach(model.albums) { album in
                ChoiceRow(
                    title: album.title, note: album.count == 1 ? "1 video" : "\(album.count) videos",
                    selected: model.album == album
                ) { close { onPick(album) } }
            }
        }
    }
}

struct VideoInfoPanel: View {
    let item: LocalVideoAsset
    let size: String?

    var body: some View {
        FloatingPanel(title: "Video info", note: item.title) {
            VStack(spacing: 12) {
                fact("Length", item.durationLabel)
                fact("Resolution", item.resolutionLabel)
                if let size { fact("Size", size) }
                fact("Created", item.created.formatted(date: .abbreviated, time: .shortened))
            }
            .padding(14)
            .glassCard()
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(PanuraTheme.onSurfaceVariant)
            Spacer(minLength: 0)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

/// A TV is connected, which is no promise that everything goes to it: half the
/// time the phone is the screen that was meant.
struct WherePanel: View {
    @Environment(\.closePanel) private var close
    let note: String
    let tv: String
    /// Something plays on it already.
    let busy: Bool
    let onTV: () -> Void
    let onQueue: () -> Void
    let onPhone: () -> Void

    var body: some View {
        FloatingPanel(title: "Where to play?", note: note) {
            PanelAction(
                text: tv, icon: "tv", note: busy ? "Replaces what is on the TV" : "Connected"
            ) { close(onTV) }
            if busy {
                PanelAction(text: "Add to queue", icon: "text.append", note: "Plays after this one") {
                    close(onQueue)
                }
            }
            PanelAction(text: "This phone", icon: "iphone", note: "The TV stays connected") { close(onPhone) }
        }
    }
}

/// Instead of the library while Panura may not read it: what it is for, and two
/// ways to watch something without allowing anything.
///
/// Apple's photo picker runs outside the app and hands back only the video
/// pointed at. The file picker reaches what Photos cannot hold: mkv, avi, ts,
/// iCloud Drive, a file somebody sent.
struct VideoAccessNote: View {
    /// iOS asks once. After a no the switch is in Settings, and picking is what
    /// works here, so that becomes the main button.
    let asked: Bool
    let preparing: Bool
    let onAllow: () -> Void
    let onPickVideo: () -> Void
    let onPickFile: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: asked ? "lock" : "photo.on.rectangle.angled")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(PanuraTheme.onSurfaceVariant)
                    .frame(width: 76, height: 76)
                    .glass(GlassShape.round(24))
                    .padding(.bottom, 6)
                Text(asked ? "Access to your videos is off" : "Allow access to your videos")
                    .font(.headline)
                    .foregroundStyle(PanuraTheme.onSurface)
                Text(
                    asked
                        ? "Panura cannot list your library without it: Settings, Panura, Photos. A video or a file you pick here plays without any access."
                        : "Panura lists the videos already on this device so you can play them with subtitles, gestures and the TV. They stay where they are: nothing is copied, uploaded or sent anywhere."
                )
                .font(.subheadline)
                .foregroundStyle(PanuraTheme.onSurfaceVariant)
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    if asked {
                        PanelButton(text: "Pick a video", icon: "play.rectangle.on.rectangle", busy: preparing, action: onPickVideo)
                        PanelAction(text: "Open a file", icon: "folder", action: onPickFile)
                        PanelAction(text: "Open Settings", icon: "gearshape", action: onAllow)
                    } else {
                        PanelButton(text: "Allow access", icon: "checkmark", action: onAllow)
                        PanelAction(
                            text: preparing ? "Getting it ready…" : "Pick a video",
                            icon: "play.rectangle.on.rectangle", action: onPickVideo
                        )
                        PanelAction(text: "Open a file", icon: "folder", action: onPickFile)
                    }
                }
                .disabled(preparing)
                .frame(maxWidth: 300)
                .padding(.top, 14)
                FloatingListEnd()
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
            .padding(.horizontal, 24)
            .padding(.top, 48)
            .frame(maxWidth: .infinity)
        }
    }
}
