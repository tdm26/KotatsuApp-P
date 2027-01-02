import NaturalLanguage
import SwiftUI
import Translation
import UIKit

/// Translates pages while you read and shows the words in the speech bubbles. Everything happens on the device.
@MainActor
final class PageTranslator: ObservableObject {
    enum Trouble: Equatable {
        case alreadyReadable, failed

        var message: String {
            switch self {
            case .alreadyReadable: return "This page is already in your language"
            case .failed: return "These pages couldn't be translated"
            }
        }
    }

    /// Languages can be translated in place from iOS 18, and on the Mac from macOS 26.
    static var isAvailable: Bool {
        if #available(iOS 18.0, macCatalyst 26.0, *) { return true }
        return false
    }

    @Published private(set) var isOn = false
    @Published private(set) var trouble: Trouble?
    /// The language of the pages, once it's known.
    @Published private(set) var source: Locale.Language?
    /// The translated pages near the one being read.
    @Published private(set) var pictures: [URL: UIImage] = [:]
    /// The language to translate into. Set when translating starts.
    private(set) var target = PageTranslator.chosenTarget
    /// The language picked in the reader's settings; empty for the device's own.
    static let targetKey = "kotatsu.reader.translate-into.v1"
    private static let titlesKey = "kotatsu.reader.translated-titles.v1"

    static var chosenTarget: Locale.Language {
        let chosen = UserDefaults.standard.string(forKey: targetKey) ?? ""
        return Locale.Language(identifier: chosen.isEmpty ? Locale.preferredLanguages.first ?? "en" : chosen)
    }

    /// Titles whose chapters open translated, because it was left on.
    static func remembers(_ mangaKey: String, in defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: titlesKey) ?? []).contains(mangaKey)
    }

    static func remember(_ isOn: Bool, for mangaKey: String, in defaults: UserDefaults = .standard) {
        var titles = (defaults.stringArray(forKey: titlesKey) ?? []).filter { $0 != mangaKey }
        if isOn { titles.append(mangaKey) }
        defaults.set(titles, forKey: titlesKey)
    }

    static func move(from oldKey: String, to newKey: String, in defaults: UserDefaults = .standard) {
        guard oldKey != newKey, remembers(oldKey, in: defaults) else { return }
        remember(false, for: oldKey, in: defaults)
        remember(true, for: newKey, in: defaults)
    }

    private struct Job {
        let texts: [String]
        let answer: CheckedContinuation<[String]?, Never>
    }

    /// What each page says in your language. Kept while the reader is open, so going back is quick.
    private var translations: [URL: [BubblePainter.Lettering]] = [:]
    /// Bubbles that go on in a picture that isn't translated yet.
    private var carried: [URL: [BubblePainter.Lettering]] = [:]
    /// The whole chapter, when its pictures follow each other without a break.
    private var strip: [Page] = []
    private var wanted: [Page] = []
    /// The pages asked for last, the most important first.
    private var near: [URL] = []
    private var jobs: [Job] = []
    private var worker: Task<Void, Never>?
    /// How tall each page is, in widths of the page.
    private var heights: [URL: CGFloat] = [:]

    func turnOn() {
        trouble = nil
        translations = [:]
        carried = [:]
        target = Self.chosenTarget
        isOn = true
    }

    func turnOff() {
        isOn = false
        worker?.cancel()
        worker = nil
        wanted = []
        pictures = [:]
        source = nil
        let left = jobs
        jobs = []
        left.forEach { $0.answer.resume(returning: nil) }
    }

    /// The pages to translate now, the most important first. Replaces what was still waiting. `strip` is the chapter of a webtoon.
    func want(_ pages: [Page], strip: [Page] = [], maxWidth: CGFloat, rightToLeft: Bool) {
        guard isOn else { return }
        self.strip = strip
        // Whole pictures are large, so only the ones close by stay.
        near = pages.map(\.url)
        if pictures.keys.contains(where: { !near.contains($0) }) { pictures = pictures.filter { near.contains($0.key) } }
        wanted = pages.filter { pictures[$0.url] == nil && translations[$0.url]?.isEmpty != true }
        guard worker == nil, !wanted.isEmpty else { return }
        worker = Task { [weak self] in
            while !Task.isCancelled, let self, let page = self.nextPage() {
                await self.translate(page, maxWidth: maxWidth, rightToLeft: rightToLeft)
            }
            if !Task.isCancelled { self?.worker = nil }
        }
    }

    /// What a page says in your language, to read it aloud. Waits a little for a page that isn't ready; nil when there's no translation.
    func words(on page: Page) async -> [SpeechBubble]? {
        for _ in 0..<60 where isOn && !Task.isCancelled {
            if let bubbles = translations[page.url] {
                guard !bubbles.isEmpty else { return nil }
                let height = max(heights[page.url] ?? 1, 0.01)
                // A bubble cut in two is read with the picture it belongs to.
                return bubbles.filter { !$0.isCarried }.map { SpeechBubble(text: $0.text, panel: $0.panel, top: max($0.area.minY, 0) / height) }
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        return nil
    }

    private func load(_ page: Page?, maxWidth: CGFloat) async -> UIImage? {
        guard let page else { return nil }
        return try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth)
    }

    private func nextPage() -> Page? {
        wanted.isEmpty ? nil : wanted.removeFirst()
    }

    private func translate(_ page: Page, maxWidth: CGFloat, rightToLeft: Bool) async {
        guard let image = try? await ImageLoader.shared.image(for: page.url, headers: page.headers, maxWidth: maxWidth), !Task.isCancelled else { return }
        if translations[page.url] == nil {
            let place = strip.firstIndex { $0.url == page.url }
            let before = place.flatMap { $0 > 0 ? strip[$0 - 1] : nil }, after = place.flatMap { $0 + 1 < strip.count ? strip[$0 + 1] : nil }
            let above = await load(before, maxWidth: maxWidth), below = await load(after, maxWidth: maxWidth)
            guard !Task.isCancelled else { return }
            let joined = await Task.detached(priority: .userInitiated) { BubblePainter.joined(image, before: above, after: below) }.value
            let height = image.size.height / image.size.width, start = joined.above / image.size.width
            heights[page.url] = height
            let ready = carried[page.url] ?? []
            let bubbles = ((try? await PageTextRecognizer.bubbles(in: joined.image, rightToLeft: rightToLeft)) ?? []).filter { bubble in
                guard bubble.text.contains(where: \.isLetter) else { return false }
                let full = joined.image.size.height / image.size.width
                let area = CGRect(x: bubble.box.minX, y: bubble.box.minY * full - start, width: bubble.box.width, height: bubble.box.height * full)
                return area.maxY > 0.005 && area.minY < height - 0.005 && !ready.contains { $0.area.intersects(area) }
            }
            guard !Task.isCancelled else { return }
            let text = bubbles.map(\.text).joined(separator: "\n")
            // Later pages keep the language: a page with two short words is easily mistaken for another one.
            if source == nil, let found = Self.language(of: text) {
                if found.languageCode == target.languageCode {
                    // Often only the credits page, so the next pages still get their turn.
                    trouble = .alreadyReadable
                    translations[page.url] = []
                    return
                }
                source = found
            }
            var letterings = ready
            if !bubbles.isEmpty {
                guard source != nil else { return }
                guard let answers = await self.answers(to: bubbles.map { SpeechBubbles.spoken($0.text) }), answers.count == bubbles.count else {
                    if !Task.isCancelled, isOn {
                        turnOff()
                        trouble = .failed
                    }
                    return
                }
                let translated = zip(bubbles, answers).map { BubblePainter.Bubble(box: $0.box, text: Self.sentence($1), panel: $0.panel) }
                let planned = await Task.detached(priority: .userInitiated) { BubblePainter.plan(translated, on: joined.image) }.value
                guard !Task.isCancelled else { return }
                for var lettering in planned {
                    lettering.area.origin.y -= start
                    letterings.append(lettering)
                    if let after, translations[after.url] == nil, lettering.area.maxY > height { carried[after.url, default: []].append(lettering.moved(by: -height)) }
                    if let before, let above, translations[before.url] == nil, lettering.area.minY < 0 {
                        carried[before.url, default: []].append(lettering.moved(by: above.size.height / above.size.width))
                    }
                }
            }
            translations[page.url] = letterings
        }
        guard let letterings = translations[page.url], !letterings.isEmpty else { return }
        let picture = await Task.detached(priority: .userInitiated) { BubblePainter.draw(letterings, on: image) }.value
        guard !Task.isCancelled else { return }
        pictures[page.url] = picture
        let sizes = pictures.mapValues { Int($0.size.width * $0.scale * $0.size.height * $0.scale) }
        let dropped = Self.dropped(from: near, sizes: sizes)
        if !dropped.isEmpty { pictures = pictures.filter { !dropped.contains($0.key) } }
    }

    /// Long webtoon pages take a lot of memory, so the least important ones go when they're too much together. The first always stays.
    static func dropped(from near: [URL], sizes: [URL: Int], limit: Int = 50_000_000) -> Set<URL> {
        var total = 0
        var dropped = Set(sizes.keys).subtracting(near)
        for (index, url) in near.enumerated() {
            guard let size = sizes[url] else { continue }
            total += size
            if index > 0, total > limit { dropped.insert(url) }
        }
        return dropped
    }

    private func answers(to texts: [String]) async -> [String]? {
        await withCheckedContinuation { jobs.append(Job(texts: texts, answer: $0)) }
    }

    /// Answers what the worker asks for as long as the view with the session is there: a session may not be used after that.
    @available(iOS 18.0, macCatalyst 26.0, *)
    func answer(with session: TranslationSession) async {
        while !Task.isCancelled {
            guard !jobs.isEmpty else {
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            let job = jobs.removeFirst()
            let requests = job.texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
            var texts = job.texts
            do {
                for response in try await session.translations(from: requests) {
                    if let place = response.clientIdentifier.flatMap(Int.init), texts.indices.contains(place) { texts[place] = response.targetText }
                }
                job.answer.resume(returning: texts)
            } catch {
                job.answer.resume(returning: nil)
            }
        }
    }

    /// Nil when there's too little text to tell.
    static func language(of text: String) -> Locale.Language? {
        guard text.filter(\.isLetter).count >= 8, let found = NLLanguageRecognizer.dominantLanguage(for: text) else { return nil }
        return Locale.Language(identifier: found.rawValue)
    }

    static func sentence(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// Reader settings: the language "Translate in the bubbles" translates into.
struct TranslationLanguagePicker: View {
    @AppStorage(PageTranslator.targetKey) private var target = ""
    @State private var languages: [String] = []

    var body: some View {
        Picker("Translate into", selection: $target) {
            Text("Device language").tag("")
            // The chosen one is always there, also before the list has loaded.
            ForEach(languages.contains(target) || target.isEmpty ? languages : [target] + languages, id: \.self) { language in
                Text(Locale.current.localizedString(forIdentifier: language) ?? language).tag(language)
            }
        }
        .task {
            guard #available(iOS 18.0, macCatalyst 26.0, *) else { return }
            let found = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
            languages = Array(Set(found)).sorted {
                (Locale.current.localizedString(forIdentifier: $0) ?? $0) < (Locale.current.localizedString(forIdentifier: $1) ?? $1)
            }
        }
    }
}

/// Keeps a translation session ready while pages are translated, and tells the translator which pages are being read.
struct TranslatesPages: ViewModifier {
    @ObservedObject var translator: PageTranslator
    /// Changes when other pages come on screen.
    let place: String
    let onPlace: () -> Void
    let onTrouble: (String) -> Void

    func body(content: Content) -> some View {
        content
            .background { session }
            .onChange(of: "\(translator.isOn)#\(place)") { _, _ in onPlace() }
            .onChange(of: translator.trouble) { _, trouble in
                if let trouble { onTrouble(trouble.message) }
            }
            .onDisappear { translator.turnOff() }
    }

    @ViewBuilder
    private var session: some View {
        if #available(iOS 18.0, macCatalyst 26.0, *) {
            if translator.isOn, let source = translator.source {
                Color.clear.translationTask(source: source, target: translator.target) { session in
                    await translator.answer(with: session)
                }
            }
        }
    }
}
