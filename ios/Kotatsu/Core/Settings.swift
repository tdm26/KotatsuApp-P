import Foundation
import SwiftUI

@MainActor
final class ContentSettingsStore: ObservableObject {
    static let shared = ContentSettingsStore()

    @Published var mode: ContentFilterMode {
        didSet { defaults.set(mode.rawValue, forKey: key) }
    }

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = ContentFilterMode.defaultsKey) {
        self.defaults = defaults
        self.key = key
        self.mode = ContentFilterMode(rawValue: defaults.string(forKey: key) ?? "") ?? .safe
    }

    /// Re-reads the saved value (after settings were synced from another device).
    func reload() {
        let saved = ContentFilterMode(rawValue: defaults.string(forKey: key) ?? "") ?? .safe
        if saved != mode { mode = saved }
    }
}

/// Reader modes match the Android reader: standard (paged), right-to-left (manga) and webtoon.
enum ReaderMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case leftToRight
    case rightToLeft
    case webtoon
    case vertical

    var id: String { rawValue }

    /// Paged modes turn whole pages; webtoon is one continuous strip.
    var isPaged: Bool { self != .webtoon }

    var title: String {
        switch self {
        case .leftToRight: return "Standard (left to right)"
        case .rightToLeft: return "Manga (right to left)"
        case .webtoon: return "Webtoon (long strip)"
        case .vertical: return "Vertical (pages, swipe up)"
        }
    }

    /// Tags sites give to comics drawn as one long strip.
    static func isLongStrip(tags: [String]) -> Bool {
        let names: Set<String> = ["webtoon", "webtoons", "long strip", "manhwa", "manhua"]
        return tags.contains { names.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
    }

    var systemImage: String {
        switch self {
        case .leftToRight: return "arrow.right.square"
        case .rightToLeft: return "arrow.left.square"
        case .webtoon: return "arrow.down.square"
        case .vertical: return "arrow.up.and.down.square"
        }
    }
}

enum ReaderBackground: String, CaseIterable, Identifiable, Sendable {
    case black, white, sepia, system, page
    var id: String { rawValue }
    var title: String { self == .page ? "Match the page" : rawValue.capitalized }
    var color: Color {
        switch self {
        // The reader puts the page's own colour over it.
        case .black, .page: return .black
        case .white: return .white
        case .sepia: return Color(red: 0.96, green: 0.92, blue: 0.83)
        case .system: return Color(.systemBackground)
        }
    }
}

@MainActor
final class ReaderSettingsStore: ObservableObject {
    static let shared = ReaderSettingsStore()

    @Published var defaultMode: ReaderMode { didSet { defaults.set(defaultMode.rawValue, forKey: Keys.mode) } }
    /// The buttons in the reader's top bar, next to its menu.
    @Published var barTools: [ReaderTool] { didSet { defaults.set(barTools.map(\.rawValue), forKey: Keys.barTools) } }
    @Published var tapToTurn: Bool { didSet { defaults.set(tapToTurn, forKey: Keys.tap) } }
    /// Taps near the top and bottom of a webtoon scroll by most of a screen.
    @Published var tapToScroll: Bool { didSet { defaults.set(tapToScroll, forKey: Keys.tapToScroll) } }
    /// The next page opens as far zoomed in as this one.
    @Published var keepsZoom: Bool { didSet { defaults.set(keepsZoom, forKey: Keys.keepsZoom) } }
    /// A drawing across two pages opens as tall as the screen when that is upright.
    @Published var fillsWidth: Bool { didSet { defaults.set(fillsWidth, forKey: Keys.fillsWidth) } }
    @Published var fillsWidePages: Bool { didSet { defaults.set(fillsWidePages, forKey: Keys.fillsWidePages) } }
    /// Off, a tap turns the page at once instead of waiting for a second tap.
    /// A page with buttons after a chapter's last one. Without it the next chapter opens right away.
    @Published var showsChapterEnd: Bool { didSet { defaults.set(showsChapterEnd, forKey: Keys.showsChapterEnd) } }
    @Published var doubleTapZoom: Bool { didSet { defaults.set(doubleTapZoom, forKey: Keys.doubleTapZoom) } }
    /// Holding a finger near the top or bottom of a webtoon scrolls until it's lifted.
    @Published var holdToScroll: Bool { didSet { defaults.set(holdToScroll, forKey: Keys.holdToScroll) } }
    @Published var keepScreenOn: Bool { didSet { defaults.set(keepScreenOn, forKey: Keys.screenOn) } }
    @Published var background: ReaderBackground { didSet { defaults.set(background.rawValue, forKey: Keys.background) } }
    @Published var webtoonGaps: Bool { didSet { defaults.set(webtoonGaps, forKey: Keys.gaps) } }
    /// Auto-scroll speed from 0 (slowest) to 1 (fastest), like Android's reader_autoscroll_speed.
    @Published var autoScrollSpeed: Double { didSet { defaults.set(autoScrollSpeed, forKey: Keys.autoSpeed) } }
    @Published var showPageNumbers: Bool { didSet { defaults.set(showPageNumbers, forKey: Keys.pageNumbers) } }
    /// Color filter (Android's reader color correction).
    @Published var colorFilter: ReaderColorFilter { didSet { saveColorFilter() } }
    /// Where taps turn pages in the paged modes.
    @Published var tapZones: TapZones {
        didSet { defaults.set(try? JSONEncoder().encode(tapZones), forKey: Keys.tapZones) }
    }
    /// Zones for the mode that pages down, when they differ from the others.
    @Published var verticalTapZones: TapZones? {
        didSet { defaults.set(verticalTapZones.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.verticalTapZones) }
    }
    /// The size of the outer tap zones, as a part of the page.
    @Published var tapEdge: Double { didSet { defaults.set(tapEdge, forKey: Keys.tapEdge) } }
    /// The page slider stands at the side of the screen in the modes that go down.
    @Published var sidePageBar: Bool { didSet { defaults.set(sidePageBar, forKey: Keys.sidePageBar) } }
    /// Two pages side by side in the paged modes (iPad and landscape).
    @Published var doublePages: DoublePageMode { didSet { defaults.set(doublePages.rawValue, forKey: Keys.doublePages) } }
    /// Points between the two pages.
    @Published var spreadGap: Double { didSet { defaults.set(spreadGap, forKey: Keys.spreadGap) } }

    /// Book spreads when the screen is wide, scrolling down when it is tall (foldables, rotation, split screen).
    @Published var adaptiveLayout: Bool { didSet { defaults.set(adaptiveLayout, forKey: Keys.adaptiveLayout) } }
    /// 0...1 sharpening for low-quality scans.
    @Published var sharpness: Double { didSet { defaults.set(sharpness, forKey: Keys.sharpness) } }
    /// Make the paper of black-and-white scans white and their ink black.
    @Published var cleansScans: Bool { didSet { defaults.set(cleansScans, forKey: Keys.cleansScans) } }
    /// Trim plain white or black margins around pages in the paged modes.
    @Published var cropBorders: Bool { didSet { defaults.set(cropBorders, forKey: Keys.cropBorders) } }
    /// Trim blank space at the top and bottom of webtoon pages so the strip has no gaps.
    @Published var trimWebtoonGaps: Bool { didSet { defaults.set(trimWebtoonGaps, forKey: Keys.trimGaps) } }
    /// Volume buttons turn pages.
    @Published var volumeButtons: Bool { didSet { defaults.set(volumeButtons, forKey: Keys.volumeButtons) } }
    /// Volume up goes forward instead of back.
    @Published var volumeButtonsInverted: Bool { didSet { defaults.set(volumeButtonsInverted, forKey: Keys.volumeInverted) } }
    /// Puts the reader's buttons on the left and swaps the tap zones, for left-handed use.
    @Published var leftHanded: Bool { didSet { defaults.set(leftHanded, forKey: Keys.leftHanded) } }
    /// Next/previous skips the same chapter from another translation group.
    @Published var skipDuplicates: Bool { didSet { defaults.set(skipDuplicates, forKey: Keys.skipDuplicates) } }
    /// Load upcoming pages and chapters early only on Wi-Fi.
    @Published var loadAheadWifiOnly: Bool { didSet { defaults.set(loadAheadWifiOnly, forKey: Keys.loadAheadWifiOnly) } }
    /// Width of the webtoon strip as a part of the screen, so pages aren't huge on an iPad or Mac.
    @Published var webtoonWidth: Double { didSet { defaults.set(webtoonWidth, forKey: Keys.webtoonWidth) } }
    /// Shows the time and battery level next to the page number.
    @Published var showClock: Bool { didSet { defaults.set(showClock, forKey: Keys.showClock) } }
    /// Webtoons, manhwa and manhua open as a long strip even when the default mode turns pages.
    @Published var stripForWebtoons: Bool { didSet { defaults.set(stripForWebtoons, forKey: Keys.stripForWebtoons) } }
    /// Keeps the reader upright or sideways, whatever the device does.
    @Published var rotation: ReaderRotation { didSet { defaults.set(rotation.rawValue, forKey: Keys.rotation) } }
    /// How pages turn in the paged modes.
    @Published var pageTurn: PageTurnStyle { didSet { defaults.set(pageTurn.rawValue, forKey: Keys.pageTurn) } }
    /// Zooms from panel to panel in the left-to-right and right-to-left modes.
    @Published var panelView: Bool { didSet { defaults.set(panelView, forKey: Keys.panelView) } }
    /// Per-manga override, like Android's per-title reader mode.
    @Published private(set) var perManga: [String: ReaderMode]
    /// Modes for library categories, by the category's id.
    @Published private(set) var perCategory: [String: ReaderMode]

    private let defaults: UserDefaults

    private enum Keys {
        static let mode = "kotatsu.reader.mode.v1"
        static let barTools = "kotatsu.reader.bar-tools.v1"
        static let tap = "kotatsu.reader.tap.v1"
        static let screenOn = "kotatsu.reader.screen-on.v1"
        static let background = "kotatsu.reader.background.v1"
        static let gaps = "kotatsu.reader.webtoon-gaps.v1"
        static let perCategory = "kotatsu.reader.per-category.v1"
        static let perManga = "kotatsu.reader.per-manga.v1"
        static let autoSpeed = "kotatsu.reader.autoscroll-speed.v1"
        static let pageNumbers = "kotatsu.reader.page-numbers.v1"
        static let colorFilter = "kotatsu.reader.color-filter.v1"
        static let tapZones = "kotatsu.reader.tap-zones.v1"
        static let verticalTapZones = "kotatsu.reader.tap-zones-vertical.v1"
        static let tapEdge = "kotatsu.reader.tap-edge.v1"
        static let sidePageBar = "kotatsu.reader.side-page-bar.v1"
        static let tapToScroll = "kotatsu.reader.tap-to-scroll.v1"
        static let keepsZoom = "kotatsu.reader.keeps-zoom.v1"
        static let fillsWidth = "kotatsu.reader.fill-width.v1"
        static let fillsWidePages = "kotatsu.reader.fill-wide-pages.v1"
        static let showsChapterEnd = "kotatsu.reader.chapter-end.v1"
        static let doubleTapZoom = "kotatsu.reader.double-tap-zoom.v1"
        static let holdToScroll = "kotatsu.reader.hold-to-scroll.v1"
        static let sharpness = "kotatsu.reader.sharpness.v1"
        static let doublePages = "kotatsu.reader.double-pages.v1"
        static let spreadGap = "kotatsu.reader.spread-gap.v1"
        static let adaptiveLayout = "kotatsu.reader.adaptive-layout.v1"
        static let cleansScans = "kotatsu.reader.clean-scans.v1"
        static let cropBorders = "kotatsu.reader.crop-borders.v1"
        static let trimGaps = "kotatsu.reader.trim-webtoon-gaps.v1"
        static let volumeButtons = "kotatsu.reader.volume-buttons.v1"
        static let volumeInverted = "kotatsu.reader.volume-inverted.v1"
        static let leftHanded = "kotatsu.reader.left-handed.v1"
        static let skipDuplicates = "kotatsu.reader.skip-duplicates.v1"
        static let loadAheadWifiOnly = "kotatsu.reader.load-ahead-wifi.v1"
        static let webtoonWidth = "kotatsu.reader.webtoon-width.v1"
        static let showClock = "kotatsu.reader.show-clock.v1"
        static let rotation = "kotatsu.reader.rotation.v1"
        static let panelView = "kotatsu.reader.panel-view.v1"
        static let pageTurn = "kotatsu.reader.page-turn.v1"
        static let stripForWebtoons = "kotatsu.reader.strip-for-webtoons.v1"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultMode = ReaderMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .webtoon
        barTools = ReaderTool.read(defaults.stringArray(forKey: Keys.barTools))
        tapToTurn = defaults.object(forKey: Keys.tap) as? Bool ?? true
        tapToScroll = defaults.bool(forKey: Keys.tapToScroll)
        keepsZoom = defaults.bool(forKey: Keys.keepsZoom)
        fillsWidth = defaults.bool(forKey: Keys.fillsWidth)
        fillsWidePages = defaults.bool(forKey: Keys.fillsWidePages)
        showsChapterEnd = defaults.object(forKey: Keys.showsChapterEnd) as? Bool ?? true
        doubleTapZoom = defaults.object(forKey: Keys.doubleTapZoom) as? Bool ?? true
        holdToScroll = defaults.object(forKey: Keys.holdToScroll) as? Bool ?? true
        keepScreenOn = defaults.object(forKey: Keys.screenOn) as? Bool ?? true
        background = ReaderBackground(rawValue: defaults.string(forKey: Keys.background) ?? "") ?? .black
        webtoonGaps = defaults.object(forKey: Keys.gaps) as? Bool ?? false
        autoScrollSpeed = defaults.object(forKey: Keys.autoSpeed) as? Double ?? 0.35
        showPageNumbers = defaults.object(forKey: Keys.pageNumbers) as? Bool ?? true
        colorFilter = defaults.data(forKey: Keys.colorFilter).flatMap { try? JSONDecoder().decode(ReaderColorFilter.self, from: $0) } ?? ReaderColorFilter()
        tapZones = defaults.data(forKey: Keys.tapZones).flatMap { try? JSONDecoder().decode(TapZones.self, from: $0) } ?? .sides
        verticalTapZones = defaults.data(forKey: Keys.verticalTapZones).flatMap { try? JSONDecoder().decode(TapZones.self, from: $0) }
        let edge = defaults.object(forKey: Keys.tapEdge) as? Double ?? TapZones.evenEdge
        tapEdge = min(max(edge, TapZones.edges.lowerBound), TapZones.edges.upperBound)
        sidePageBar = defaults.bool(forKey: Keys.sidePageBar)
        sharpness = defaults.object(forKey: Keys.sharpness) as? Double ?? 0
        doublePages = DoublePageMode(rawValue: defaults.string(forKey: Keys.doublePages) ?? "") ?? .landscape
        spreadGap = min(max(defaults.double(forKey: Keys.spreadGap), 0), 60)
        adaptiveLayout = defaults.object(forKey: Keys.adaptiveLayout) as? Bool ?? true
        cleansScans = defaults.bool(forKey: Keys.cleansScans)
        cropBorders = defaults.bool(forKey: Keys.cropBorders)
        trimWebtoonGaps = defaults.bool(forKey: Keys.trimGaps)
        volumeButtons = defaults.bool(forKey: Keys.volumeButtons)
        volumeButtonsInverted = defaults.bool(forKey: Keys.volumeInverted)
        leftHanded = defaults.bool(forKey: Keys.leftHanded)
        skipDuplicates = defaults.object(forKey: Keys.skipDuplicates) as? Bool ?? true
        loadAheadWifiOnly = defaults.object(forKey: Keys.loadAheadWifiOnly) as? Bool ?? false
        webtoonWidth = min(max(defaults.object(forKey: Keys.webtoonWidth) as? Double ?? 1, 0.3), 1)
        showClock = defaults.object(forKey: Keys.showClock) as? Bool ?? false
        stripForWebtoons = defaults.object(forKey: Keys.stripForWebtoons) as? Bool ?? true
        rotation = ReaderRotation(rawValue: defaults.string(forKey: Keys.rotation) ?? "") ?? .automatic
        panelView = defaults.bool(forKey: Keys.panelView)
        pageTurn = PageTurnStyle(rawValue: defaults.string(forKey: Keys.pageTurn) ?? "") ?? .slide
        let raw = defaults.dictionary(forKey: Keys.perManga) as? [String: String] ?? [:]
        perManga = raw.compactMapValues(ReaderMode.init(rawValue:))
        perCategory = (defaults.dictionary(forKey: Keys.perCategory) as? [String: String] ?? [:]).compactMapValues(ReaderMode.init(rawValue:))
    }

    /// Re-reads every value (after settings were synced from another device).
    func reload() {
        let fresh = ReaderSettingsStore(defaults: defaults)
        defaultMode = fresh.defaultMode
        barTools = fresh.barTools
        tapToTurn = fresh.tapToTurn
        tapToScroll = fresh.tapToScroll
        keepsZoom = fresh.keepsZoom
        fillsWidth = fresh.fillsWidth
        fillsWidePages = fresh.fillsWidePages
        showsChapterEnd = fresh.showsChapterEnd
        doubleTapZoom = fresh.doubleTapZoom
        holdToScroll = fresh.holdToScroll
        keepScreenOn = fresh.keepScreenOn
        background = fresh.background
        webtoonGaps = fresh.webtoonGaps
        autoScrollSpeed = fresh.autoScrollSpeed
        showPageNumbers = fresh.showPageNumbers
        colorFilter = fresh.colorFilter
        tapZones = fresh.tapZones
        verticalTapZones = fresh.verticalTapZones
        tapEdge = fresh.tapEdge
        sidePageBar = fresh.sidePageBar
        sharpness = fresh.sharpness
        doublePages = fresh.doublePages
        spreadGap = fresh.spreadGap
        adaptiveLayout = fresh.adaptiveLayout
        cleansScans = fresh.cleansScans
        cropBorders = fresh.cropBorders
        trimWebtoonGaps = fresh.trimWebtoonGaps
        volumeButtons = fresh.volumeButtons
        volumeButtonsInverted = fresh.volumeButtonsInverted
        leftHanded = fresh.leftHanded
        skipDuplicates = fresh.skipDuplicates
        loadAheadWifiOnly = fresh.loadAheadWifiOnly
        webtoonWidth = fresh.webtoonWidth
        showClock = fresh.showClock
        stripForWebtoons = fresh.stripForWebtoons
        rotation = fresh.rotation
        pageTurn = fresh.pageTurn
        panelView = fresh.panelView
        perManga = fresh.perManga
        perCategory = fresh.perCategory
    }

    /// Whether pages may load before they're needed on this connection.
    var mayLoadAhead: Bool { !loadAheadWifiOnly || NetworkStatus.shared.isOnUnmeteredNetwork }

    func tapZones(for mode: ReaderMode) -> TapZones {
        mode == .vertical ? verticalTapZones ?? tapZones : tapZones
    }

    private func saveColorFilter() {
        defaults.set(try? JSONEncoder().encode(colorFilter), forKey: Keys.colorFilter)
    }

    /// Scroll speed in points per second (same curve as Android's AutoScrollMotion: 24…1800 dp/s).
    var autoScrollPointsPerSecond: Double { AutoScrollMath.pointsPerSecond(autoScrollSpeed) }
    /// Seconds to stay on a page in paged modes (45 s … 1.5 s).
    var autoScrollPageSeconds: Double { AutoScrollMath.pageSeconds(autoScrollSpeed) }

    /// The mode chosen for this title or for its category, or the one that suits it.
    func mode(for mangaKey: String, tags: [String] = [], categories: [UUID] = []) -> ReaderMode {
        if let chosen = perManga[mangaKey] ?? categories.lazy.compactMap({ self.perCategory[$0.uuidString] }).first { return chosen }
        if stripForWebtoons, defaultMode.isPaged, ReaderMode.isLongStrip(tags: tags) { return .webtoon }
        // A comic file can say which way its pages go.
        if defaultMode == .leftToRight || defaultMode == .rightToLeft, let isRightToLeft = ComicDirection.isRightToLeft(mangaKey, defaults: defaults) {
            return isRightToLeft ? .rightToLeft : .leftToRight
        }
        return defaultMode
    }

    /// Nil goes back to the usual mode.
    func setMode(_ mode: ReaderMode?, forCategory id: UUID) {
        perCategory[id.uuidString] = mode
        defaults.set(perCategory.mapValues(\.rawValue), forKey: Keys.perCategory)
    }

    func setMode(_ mode: ReaderMode, for mangaKey: String) {
        perManga[mangaKey] = mode
        defaults.set(perManga.mapValues(\.rawValue), forKey: Keys.perManga)
    }

    /// A title that moves to another site is still read the same way.
    func moveMode(from oldKey: String, to newKey: String) {
        guard oldKey != newKey, let mode = perManga.removeValue(forKey: oldKey) else { return }
        setMode(perManga[newKey] ?? mode, for: newKey)
    }
}

/// Brightness, contrast, grayscale and invert applied on top of the pages.
struct ReaderColorFilter: Codable, Equatable, Sendable {
    /// 0 = normal, up to 0.8 = much darker.
    var dimming: Double = 0
    /// 1 = normal.
    var contrast: Double = 1
    var grayscale = false
    var invert = false

    var isActive: Bool { self != ReaderColorFilter() }
}

enum AutoScrollMath {
    static func pointsPerSecond(_ preference: Double) -> Double {
        let value = min(max(preference, 0), 1)
        return 24 * pow(1800.0 / 24.0, value)
    }

    static func pageSeconds(_ preference: Double) -> Double {
        let value = min(max(preference, 0), 1)
        return 45 * pow(1.5 / 45.0, value)
    }
}

/// Android's "double pages" reader option.
enum DoublePageMode: String, CaseIterable, Identifiable, Sendable {
    case off, landscape, always

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .landscape: return "When the screen is wide"
        case .always: return "Always"
        }
    }

    /// Wide means landscape and at least 600 points across (iPad, or a big iPhone on its side).
    func isActive(size: CGSize) -> Bool {
        switch self {
        case .off: return false
        case .always: return true
        case .landscape: return size.width > size.height && size.width >= 600
        }
    }
}

/// Groups pages into two-page spreads. The first page (usually the cover) stays alone, like a book.
enum PageSpreads {
    /// `wide` pages are already drawn as two pages, so they stay alone too.
    static func make(count: Int, coverAlone: Bool = true, wide: Set<Int> = []) -> [[Int]] {
        guard count > 0 else { return [] }
        var result: [[Int]] = []
        var index = 0
        if coverAlone { result.append([0]); index = 1 }
        while index < count {
            let pairs = index + 1 < count && !wide.contains(index) && !wide.contains(index + 1)
            result.append(pairs ? [index, index + 1] : [index])
            index += pairs ? 2 : 1
        }
        return result
    }

    /// Whether two pages share the screen. One page as wide as the screen was asked for by hand, so it goes before
    /// pairs that come from the screen's shape, but not before "Always".
    static func areShown(book: Bool, mode: DoublePageMode, size: CGSize, fillsWidth: Bool) -> Bool {
        mode == .always || (!fillsWidth && (book || mode.isActive(size: size)))
    }

    static func isWide(_ size: CGSize) -> Bool { size.width > size.height * 1.15 }

    static func spread(containing page: Int, in spreads: [[Int]]) -> [Int]? {
        spreads.first { $0.contains(page) }
    }
}

/// Picks the reader layout from the screen's shape. The iPhone Duo and other foldables need nothing more: this only looks
/// at the reader's size: it works the same for rotation, an unfolded foldable, iPad Split View and Slide Over.
enum AdaptiveLayout {
    enum Shape: Equatable, Sendable { case wide, tall, other }

    struct Result: Equatable, Sendable {
        var mode: ReaderMode
        /// Show two pages side by side like an open book.
        var book: Bool
    }

    static func shape(of size: CGSize) -> Shape {
        guard size.width > 0, size.height > 0 else { return .other }
        if size.height > size.width * 1.15 { return .tall }
        if size.width >= size.height && size.width >= 600 { return .wide }
        return .other
    }

    /// `keepsPages`: something that needs separate pages is on, so a tall screen doesn't turn them into a strip.
    static func resolve(chosen: ReaderMode, size: CGSize, enabled: Bool, keepsPages: Bool = false) -> Result {
        guard enabled else { return Result(mode: chosen, book: false) }
        switch shape(of: size) {
        case .wide:
            // Long-strip webtoons don't make sense as a book, so they stay a strip.
            if chosen == .webtoon { return Result(mode: .webtoon, book: false) }
            return Result(mode: chosen == .rightToLeft ? .rightToLeft : .leftToRight, book: true)
        case .tall:
            if !keepsPages, chosen == .leftToRight || chosen == .rightToLeft { return Result(mode: .webtoon, book: false) }
            return Result(mode: chosen, book: false)
        case .other:
            return Result(mode: chosen, book: false)
        }
    }
}
