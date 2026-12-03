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
}

/// Reader modes match the Android reader: standard (paged), right-to-left (manga) and webtoon.
enum ReaderMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case leftToRight
    case rightToLeft
    case webtoon

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leftToRight: return "Standard (left to right)"
        case .rightToLeft: return "Manga (right to left)"
        case .webtoon: return "Webtoon (long strip)"
        }
    }

    var systemImage: String {
        switch self {
        case .leftToRight: return "arrow.right.square"
        case .rightToLeft: return "arrow.left.square"
        case .webtoon: return "arrow.down.square"
        }
    }
}

enum ReaderBackground: String, CaseIterable, Identifiable, Sendable {
    case black, white, system
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .black: return .black
        case .white: return .white
        case .system: return Color(.systemBackground)
        }
    }
}

@MainActor
final class ReaderSettingsStore: ObservableObject {
    static let shared = ReaderSettingsStore()

    @Published var defaultMode: ReaderMode { didSet { defaults.set(defaultMode.rawValue, forKey: Keys.mode) } }
    @Published var tapToTurn: Bool { didSet { defaults.set(tapToTurn, forKey: Keys.tap) } }
    @Published var keepScreenOn: Bool { didSet { defaults.set(keepScreenOn, forKey: Keys.screenOn) } }
    @Published var background: ReaderBackground { didSet { defaults.set(background.rawValue, forKey: Keys.background) } }
    @Published var webtoonGaps: Bool { didSet { defaults.set(webtoonGaps, forKey: Keys.gaps) } }
    /// Per-manga override, like Android's per-title reader mode.
    @Published private(set) var perManga: [String: ReaderMode]

    private let defaults: UserDefaults

    private enum Keys {
        static let mode = "kotatsu.reader.mode.v1"
        static let tap = "kotatsu.reader.tap.v1"
        static let screenOn = "kotatsu.reader.screen-on.v1"
        static let background = "kotatsu.reader.background.v1"
        static let gaps = "kotatsu.reader.webtoon-gaps.v1"
        static let perManga = "kotatsu.reader.per-manga.v1"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaultMode = ReaderMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .webtoon
        tapToTurn = defaults.object(forKey: Keys.tap) as? Bool ?? true
        keepScreenOn = defaults.object(forKey: Keys.screenOn) as? Bool ?? true
        background = ReaderBackground(rawValue: defaults.string(forKey: Keys.background) ?? "") ?? .black
        webtoonGaps = defaults.object(forKey: Keys.gaps) as? Bool ?? false
        let raw = defaults.dictionary(forKey: Keys.perManga) as? [String: String] ?? [:]
        perManga = raw.compactMapValues(ReaderMode.init(rawValue:))
    }

    func mode(for mangaKey: String) -> ReaderMode {
        perManga[mangaKey] ?? defaultMode
    }

    func setMode(_ mode: ReaderMode, for mangaKey: String) {
        perManga[mangaKey] = mode
        defaults.set(perManga.mapValues(\.rawValue), forKey: Keys.perManga)
    }
}
