import SwiftUI

/// The reader's settings in groups. They show one under the other in the reader, and each on a page of its own in Settings › Reader.
enum ReaderPart: String, CaseIterable, Identifiable, Hashable {
    case display, taps, webtoons, layout, color, screen, chapters, voice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .display: return "Display"
        case .taps: return "Taps and buttons"
        case .webtoons: return "Webtoons"
        case .layout: return "Layout"
        case .color: return "Brightness and color"
        case .screen: return "Screen shape"
        case .chapters: return "Chapters"
        case .voice: return "Read aloud and translate"
        }
    }

    var systemImage: String {
        switch self {
        case .display: return "iphone"
        case .taps: return "hand.tap"
        case .webtoons: return "scroll"
        case .layout: return "book.pages"
        case .color: return "sun.max"
        case .screen: return "rotate.right"
        case .chapters: return "list.bullet"
        case .voice: return "speaker.wave.2"
        }
    }

    /// The names of its settings, as shown there.
    var settings: [String] {
        switch self {
        case .display: return ["Show page numbers", "Show time and battery", "Buttons in the top bar", "Page slider at the side when pages go down", "Keep screen on", "Crop page borders", "Whiten yellow or grey scans"]
        case .taps: return ["Tap to turn pages", "Tap zones", "Tap top or bottom to scroll webtoons", "Hold top or bottom to keep scrolling", "Double-tap to zoom", "Volume buttons turn pages", "Volume up goes forward", "Left-handed controls"]
        case .webtoons: return ["Gaps between webtoon pages", "Trim blank space between webtoon pages", "Webtoon width"]
        case .layout: return ["Keep zoom on the next page", "Fill the width when the screen is wide", "Zoom in on wide pages", "Turning pages", "Two pages side by side", "Space between two pages", "Background"]
        case .color: return ["Brightness", "Contrast", "Sharpen", "Grayscale", "Invert colors", "Warmer and darker in the evening"]
        case .screen: return ["Fit layout to screen shape", "Rotation"]
        case .chapters: return ["Skip duplicate chapters", "Show a page between chapters", "Load ahead only on Wi-Fi"]
        case .voice: return ["Reading speed", "Translate into"]
        }
    }

    func matches(_ words: [Substring]) -> Bool { Self.holds(words, in: settings, title: title) }

    /// Whether one of the names has every word, counting the title too.
    static func holds(_ words: [Substring], in names: [String], title: String) -> Bool {
        names.contains { name in words.allSatisfy { (name + " " + title).localizedStandardContains($0) } }
    }
}

/// One group's settings, for a form.
struct ReaderPartSections: View {
    let part: ReaderPart
    @EnvironmentObject private var settings: ReaderSettingsStore
    @AppStorage(PageSpeaker.speedKey) private var speechSpeed = 1.0

    var body: some View {
        switch part {
        case .display: display
        case .taps: taps
        case .webtoons: webtoons
        case .layout: layout
        case .color: color
        case .screen: screen
        case .chapters: chapters
        case .voice: voice
        }
    }

    private var display: some View {
        Section("Display") {
            Toggle("Show page numbers", isOn: $settings.showPageNumbers)
            if settings.showPageNumbers {
                Toggle("Show time and battery", isOn: $settings.showClock)
            }
            NavigationLink("Buttons in the top bar") { ReaderToolsEditor() }
            Toggle("Page slider at the side when pages go down", isOn: $settings.sidePageBar)
            Toggle("Keep screen on", isOn: $settings.keepScreenOn)
            Toggle("Crop page borders", isOn: $settings.cropBorders)
            Toggle("Whiten yellow or grey scans", isOn: $settings.cleansScans)
        }
    }

    private var taps: some View {
        Section {
            Toggle("Tap to turn pages", isOn: $settings.tapToTurn)
            if settings.tapToTurn {
                NavigationLink("Tap zones") { TapZonesEditor() }
            }
            Toggle("Tap top or bottom to scroll webtoons", isOn: $settings.tapToScroll)
            Toggle("Hold top or bottom to keep scrolling", isOn: $settings.holdToScroll)
            Toggle("Double-tap to zoom", isOn: $settings.doubleTapZoom)
            Toggle("Volume buttons turn pages", isOn: $settings.volumeButtons)
            if settings.volumeButtons {
                Toggle("Volume up goes forward", isOn: $settings.volumeButtonsInverted)
            }
            Toggle("Left-handed controls", isOn: $settings.leftHanded)
        } header: {
            Text("Taps and buttons")
        } footer: {
            Text("Left-handed controls move the buttons to the left and swap the left and right tap zones.\n\nVolume down goes to the next page unless you swap it. The volume stays the same while the reader is open.\n\nWith a keyboard: arrow keys and space move, N and P change chapter, B bookmarks, M shows the menu and Esc closes.\n\nWith a game controller: A and the shoulder buttons turn pages, the triggers change chapter, X bookmarks, Y shows the menu and B closes.\n\nWith an Apple Pencil that has them: a double-tap turns the page and a squeeze goes back.")
        }
    }

    private var webtoons: some View {
        Section("Webtoons") {
            Toggle("Gaps between webtoon pages", isOn: $settings.webtoonGaps)
            Toggle("Trim blank space between webtoon pages", isOn: $settings.trimWebtoonGaps)
            LabeledContent("Webtoon width: \(Int((settings.webtoonWidth * 100).rounded()))%") {
                Slider(value: $settings.webtoonWidth, in: 0.3...1, step: 0.05)
                    .accessibilityLabel("Webtoon width")
            }
        }
    }

    private var layout: some View {
        Section {
            Toggle("Keep zoom on the next page", isOn: $settings.keepsZoom)
            Toggle("Fill the width when the screen is wide", isOn: $settings.fillsWidth)
            Toggle("Zoom in on wide pages", isOn: $settings.fillsWidePages)
            Picker("Turning pages", selection: $settings.pageTurn) {
                ForEach(PageTurnStyle.allCases) { Text($0.title).tag($0) }
            }
            Picker("Two pages side by side", selection: $settings.doublePages) {
                ForEach(DoublePageMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Space between two pages", selection: $settings.spreadGap) {
                Text("None").tag(0.0)
                Text("Small").tag(8.0)
                Text("Large").tag(24.0)
            }
            Picker("Background", selection: $settings.background) {
                ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Layout")
        } footer: {
            Text("Curl works in the left-to-right and right-to-left modes. No animation is for taps, keys and volume buttons; swiping still slides the page. Filling the width is for an iPad or a phone held sideways: a tap goes down the page first, then to the next one. Two pages side by side then only show when that is set to Always.")
        }
    }

    @ViewBuilder
    private var color: some View {
        Section("Brightness and color") {
            LabeledContent("Brightness") {
                Slider(value: Binding(
                    get: { 1 - settings.colorFilter.dimming },
                    set: { settings.colorFilter.dimming = 1 - $0 }
                ), in: 0.2...1)
            }
            LabeledContent("Contrast") {
                Slider(value: $settings.colorFilter.contrast, in: 0.5...1.5)
            }
            LabeledContent("Sharpen") {
                Slider(value: $settings.sharpness, in: 0...1, step: 0.25)
            }
            Toggle("Grayscale", isOn: $settings.colorFilter.grayscale)
            Toggle("Invert colors", isOn: $settings.colorFilter.invert)
            if settings.colorFilter.isActive {
                Button("Reset color filter") { settings.colorFilter = ReaderColorFilter() }
            }
        }
        EveningShadeSettings()
    }

    private var screen: some View {
        Section {
            Toggle("Fit layout to screen shape", isOn: $settings.adaptiveLayout)
            #if !targetEnvironment(macCatalyst)
            Picker("Rotation", selection: $settings.rotation) {
                ForEach(ReaderRotation.allCases) { Text($0.title).tag($0) }
            }
            #endif
        } header: {
            Text("Screen shape")
        } footer: {
            Text("When the screen is wide (landscape, an unfolded foldable, or a big split-screen window), manga opens like a book with two pages side by side. When it is tall like a normal iPhone, pages scroll down. Webtoons stay a long strip. It switches by itself when you rotate, unfold or resize.")
        }
    }

    private var chapters: some View {
        Section {
            Toggle("Skip duplicate chapters", isOn: $settings.skipDuplicates)
            Toggle("Show a page between chapters", isOn: $settings.showsChapterEnd)
            Toggle("Load ahead only on Wi-Fi", isOn: $settings.loadAheadWifiOnly)
        } header: {
            Text("Chapters")
        } footer: {
            Text("When several groups translated the same chapter, you only read it once. Without a page between chapters, turning the last page opens the next chapter. Webtoons always show the end. The next chapter loads while you finish this one, so it opens faster.")
        }
    }

    @ViewBuilder
    private var voice: some View {
        Section {
            LabeledContent("Speed: \(Int((speechSpeed * 100).rounded()))%") {
                Slider(value: $speechSpeed, in: PageSpeaker.speeds, step: 0.1)
                    .accessibilityLabel("Reading speed")
            }
        } header: {
            Text("Read aloud")
        } footer: {
            Text("Start it from the page tools (⋯) in the reader. The phone reads the speech bubbles and turns the pages. With \"Translate in the bubbles\" on, you hear the translation. It works best with clearly lettered text.")
        }
        if PageTranslator.isAvailable {
            Section {
                TranslationLanguagePicker()
            } header: {
                Text("Translate in the bubbles")
            } footer: {
                Text("Turn it on from the page tools (⋯) in the reader; the app remembers it for each title. Pages are translated on your device, which may first ask to download a language. A new language counts the next time you turn it on.")
            }
        }
    }
}

/// A group on its own page in Settings.
struct ReaderPartPage: View {
    let part: ReaderPart

    var body: some View {
        Form { ReaderPartSections(part: part) }
            .navigationTitle(part.title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
