import SwiftUI

/// Which player gestures are live, and how far a swipe has to travel — Android's
/// Gestures screen.
///
/// Switches rather than a fixed set, because these conflict with how people
/// actually hold a phone: a light grip drags the brightness gesture every time
/// the video is picked up, and someone who scrubs by dragging wants that and
/// nothing else. Each one that is off is simply ignored by the player.
struct GesturePreferencesView: View {
    @AppStorage("gesture_seek") private var seek = true
    @AppStorage("gesture_brightness") private var brightness = true
    @AppStorage("gesture_volume") private var volume = true
    @AppStorage("gesture_zoom") private var zoom = true
    @AppStorage("gesture_double_tap") private var doubleTap = true
    @AppStorage("gesture_long_press") private var longPress = true
    /// Multiplier on how far a drag moves what it controls. 1.0 = a full screen
    /// width is the full range.
    @AppStorage("gesture_sensitivity") private var sensitivity = 1.0
    @AppStorage("skip_interval") private var skipInterval = 10

    var body: some View {
        SettingsList {
            SettingsSection(title: "Swipes") {
                GlassSwitchRow(
                    icon: "arrow.left.and.right", title: "Swipe to seek",
                    note: "Drag left or right anywhere on the video", first: true, isOn: $seek
                )
                GlassSwitchRow(
                    icon: "sun.max", title: "Swipe for brightness",
                    note: "Drag up or down on the left half", isOn: $brightness
                )
                GlassSwitchRow(
                    icon: "speaker.wave.2", title: "Swipe for volume",
                    note: "Drag up or down on the right half", isOn: $volume
                )
                GlassSwitchRow(
                    icon: "arrow.up.left.and.arrow.down.right", title: "Pinch to zoom",
                    note: "Pinch to fill the screen, two fingers to move the picture", isOn: $zoom
                )
                SettingsChoiceRow(
                    icon: "dial.medium", title: "Sensitivity",
                    note: "How far a swipe moves what it controls",
                    choices: [("Low", 0.6), ("Normal", 1.0), ("High", 1.6)], selection: $sensitivity
                )
            }
            SettingsSection(title: "Taps") {
                GlassSwitchRow(
                    icon: "hand.tap", title: "Double tap to skip",
                    note: "Tap either side to jump by the skip interval", first: true, isOn: $doubleTap
                )
                GlassSwitchRow(
                    icon: "hare", title: "Hold to speed up",
                    note: "Press and hold for 2× while held", isOn: $longPress
                )
                SettingsChoiceRow(
                    icon: "goforward", title: "Skip interval",
                    note: "The skip buttons and the double-tap jump",
                    choices: [("10 s", 10), ("15 s", 15), ("30 s", 30)], selection: $skipInterval
                )
            }
        }
    }
}

/// What each video in Internal Storage shows. Fewer than on Android: Photos owns
/// the folders and the thumbnails here.
struct LocalVideoPreferencesView: View {
    @AppStorage("mark_last_played") private var markLastPlayed = true
    @AppStorage("show_extension") private var showExtension = true

    var body: some View {
        SettingsList {
            SettingsSection(
                footer: "Folders and thumbnails are managed by the Photos library, so there is nothing to set for them here."
            ) {
                GlassSwitchRow(
                    icon: "bookmark", title: "Mark last played",
                    note: "Point out the video you played most recently", first: true, isOn: $markLastPlayed
                )
                GlassSwitchRow(
                    icon: "doc.text", title: "Show file extension",
                    note: "\"holiday.mp4\" rather than \"holiday\"", isOn: $showExtension
                )
            }
        }
    }
}
