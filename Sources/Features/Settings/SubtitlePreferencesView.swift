import SwiftUI

/// Subtitle look and decoding — Android's Subtitle settings screen, minus the
/// two entries that mean nothing here (system caption style is an Android
/// accessibility service, and its font list is the system's font directory).
///
/// VLC reads the look when its player is made and the rest when media opens (see
/// `VLCPlayerModel.rendererOptions`), so a change while playing re-opens the
/// media; size and position apply live. The
/// Apple player applies them live: as text style rules for subtitles inside the
/// stream, and through `SubtitleOverlay` for files sniffed from the page.
struct SubtitlePreferencesView: View {
    @AppStorage("subtitle_size") private var size = 24
    @AppStorage("subtitle_color") private var color = 0xFFFFFF
    @AppStorage("subtitle_background") private var background = false
    @AppStorage("subtitle_bold") private var bold = false
    @AppStorage("subtitle_outline") private var outline = 4
    @AppStorage("subtitle_font") private var font = ""
    @AppStorage(SubtitlePosition.key) private var position = SubtitlePosition.standard
    @AppStorage("subtitle_encoding") private var encoding = ""
    @AppStorage("subtitle_embedded_styles") private var embeddedStyles = true
    @AppStorage("preferred_subtitle_language") private var preferredLanguage = ""

    /// Families that ship with iOS, so a name here always resolves. Written the
    /// way libVLC wants them — the family name, not the PostScript name.
    static let fonts: [(String, String)] = [
        ("Default", ""),
        ("Helvetica", "Helvetica"),
        ("Avenir Next", "Avenir Next"),
        ("Georgia", "Georgia"),
        ("Verdana", "Verdana"),
        ("Courier New", "Courier New"),
    ]

    /// The encodings that actually come up. Auto handles UTF-8 and guesses the
    /// rest, which is why a Windows-1256 Arabic .srt arrives as mojibake until
    /// it is named here.
    static let encodings: [(String, String)] = [
        ("Auto", ""),
        ("Unicode (UTF-8)", "UTF-8"),
        ("Western (Windows-1252)", "Windows-1252"),
        ("Cyrillic (Windows-1251)", "Windows-1251"),
        ("Arabic (Windows-1256)", "Windows-1256"),
        ("Hebrew (Windows-1255)", "Windows-1255"),
        ("Greek (Windows-1253)", "Windows-1253"),
        ("Turkish (Windows-1254)", "Windows-1254"),
        ("Japanese (Shift-JIS)", "Shift_JIS"),
        ("Simplified Chinese (GBK)", "GBK"),
        ("Traditional Chinese (Big5)", "Big5"),
    ]

    var body: some View {
        SettingsList {
            SettingsSection {
                SettingsMenuRow(
                    icon: "globe", title: "Preferred language",
                    note: "Picks a matching track on every video", first: true,
                    choices: [("None", "")] + Self.languages.map { ($0, $0) }, selection: $preferredLanguage
                )
            }
            SettingsSection(title: "Text") {
                SettingsMenuRow(
                    icon: "textformat.size", title: "Size", first: true,
                    choices: [("Small", 16), ("Medium", 24), ("Large", 34), ("Extra large", 44)],
                    selection: $size
                )
                SettingsMenuRow(icon: "textformat", title: "Font", choices: Self.fonts, selection: $font)
                SettingsMenuRow(
                    icon: "paintpalette", title: "Colour",
                    choices: [("White", 0xFFFFFF), ("Yellow", 0xFFFF00), ("Cyan", 0x00FFFF), ("Grey", 0xBBBBBB)],
                    selection: $color
                )
                GlassSwitchRow(
                    icon: "bold", title: "Bold", note: "Heavier strokes, easier over busy footage", isOn: $bold
                )
                GlassGroupRow(
                    icon: "arrow.up.and.down", title: "Position", note: "\(position)% up from the bottom"
                ) {
                    Stepper("Position", value: $position, in: SubtitlePosition.range, step: SubtitlePosition.step)
                        .labelsHidden()
                }
            }
            SettingsSection(
                title: "Legibility",
                footer: "An outline keeps white text readable over bright frames; a background does it more forcefully, at the cost of covering more of the picture."
            ) {
                SettingsMenuRow(
                    icon: "circle.dashed", title: "Outline", note: "Dark edge around each letter", first: true,
                    choices: [("None", 0), ("Thin", 2), ("Medium", 4), ("Thick", 8)], selection: $outline
                )
                GlassSwitchRow(
                    icon: "rectangle.fill", title: "Background", note: "Solid box behind the text",
                    isOn: $background
                )
            }
            SettingsSection(
                title: "Files",
                footer: "Turn embedded styles off to force every line into the look set above, for a file whose own styling is unreadable."
            ) {
                SettingsMenuRow(
                    icon: "character.textbox", title: "Text encoding",
                    note: "For subtitle files that arrive as gibberish", first: true,
                    choices: Self.encodings, selection: $encoding
                )
                GlassSwitchRow(
                    icon: "wand.and.stars", title: "Use embedded styles",
                    note: "Honour the fonts, colours and positions a subtitle file carries", isOn: $embeddedStyles
                )
            }
        }
    }

    /// Same list the player's own picker offers.
    static let languages = [
        "English", "Hindi", "Tamil", "Telugu", "Malayalam", "Kannada", "Marathi",
        "Bengali", "Spanish", "French", "German", "Italian", "Arabic", "Japanese",
        "Korean", "Chinese", "Russian", "Portuguese", "Turkish",
    ]
}
