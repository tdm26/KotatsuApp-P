import CoreTransferable
import NaturalLanguage
import SwiftUI
import UniformTypeIdentifiers

/// Splits what a bubble says into words, for looking them up.
enum PageWords {
    struct Piece: Equatable, Identifiable, Sendable {
        let id: Int
        let text: String
        /// False for spaces and punctuation.
        let isWord: Bool
    }

    static func split(_ text: String) -> [Piece] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        if let language = NLLanguageRecognizer.dominantLanguage(for: text) { tokenizer.setLanguage(language) }
        var pieces: [Piece] = []
        var end = text.startIndex
        func add(_ range: Range<String.Index>, isWord: Bool) {
            let part = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !part.isEmpty { pieces.append(Piece(id: pieces.count, text: part, isWord: isWord)) }
        }
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if end < range.lowerBound { add(end..<range.lowerBound, isWord: false) }
            add(range, isWord: true)
            end = range.upperBound
            return true
        }
        if end < text.endIndex { add(end..<text.endIndex, isWord: false) }
        return pieces
    }

    /// How a word written in Chinese characters is said: hiragana for Japanese, pinyin for Chinese. Nil for other words.
    static func reading(of word: String, in sentence: String) -> String? {
        guard word.range(of: #"\p{Han}"#, options: .regularExpression) != nil else { return nil }
        let isJapanese = sentence.range(of: #"[\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
            || NLLanguageRecognizer.dominantLanguage(for: sentence) == .japanese
        guard isJapanese else { return word.applyingTransform(.toLatin, reverse: false) }
        let text = word as CFString
        let all = CFRange(location: 0, length: CFStringGetLength(text))
        guard let tokenizer = CFStringTokenizerCreate(nil, text, all, kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale) else { return nil }
        var reading = ""
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String else { return nil }
            reading += latin.applyingTransform(.latinToHiragana, reverse: false) ?? latin
        }
        return reading.isEmpty || reading == word ? nil : reading
    }
}

/// A word kept from a page. Removed ones stay as a mark, so that removing them reaches other devices too.
struct SavedWord: Codable, Equatable, Identifiable, Sendable {
    var word: String
    var reading: String?
    var sentence: String
    var title: String
    var updatedAt: Date
    var isRemoved = false

    var id: String { word }
}

@MainActor
final class SavedWords: ObservableObject {
    static let shared = SavedWords()

    /// By word, with the removed ones.
    @Published private(set) var all: [String: SavedWord]
    private let file: JSONFileStore<[String: SavedWord]>?

    /// Pass nil to keep words in memory only (tests).
    init(filename: String? = "words.json") {
        file = filename.map { JSONFileStore(filename: $0) }
        all = file?.load() ?? [:]
    }

    /// Newest first.
    var words: [SavedWord] { all.values.filter { !$0.isRemoved }.sorted { $0.updatedAt > $1.updatedAt } }

    func contains(_ word: String) -> Bool { all[word].map { !$0.isRemoved } ?? false }

    func add(_ word: String, reading: String?, sentence: String, title: String, now: Date = Date()) {
        all[word] = SavedWord(word: word, reading: reading, sentence: sentence, title: title, updatedAt: now)
        file?.save(all)
    }

    func remove(_ word: String, now: Date = Date()) {
        guard var saved = all[word] else { return }
        saved.isRemoved = true
        saved.updatedAt = now
        all[word] = saved
        file?.save(all)
    }

    /// Takes words from a backup or another device; the newest version of each wins.
    func merge(_ incoming: [String: SavedWord]) {
        let newer = incoming.filter { $0.value.updatedAt > (all[$0.key]?.updatedAt ?? .distantPast) }
        guard !newer.isEmpty else { return }
        all.merge(newer) { $1 }
        file?.save(all)
    }

    /// Lines of word, reading, sentence and title with tabs between them, which Anki and spreadsheets open.
    nonisolated static func table(_ words: [SavedWord]) -> String {
        words.map { word in
            [word.word, word.reading ?? "", word.sentence, word.title]
                .map { $0.components(separatedBy: CharacterSet(charactersIn: "\t\n\r\"")).filter { !$0.isEmpty }.joined(separator: " ") }
                .joined(separator: "\t")
        }.joined(separator: "\n") + "\n"
    }
}

/// A page's text for the words sheet.
struct PageText: Identifiable {
    let id = UUID()
    let bubbles: [String]
}

/// The text of a page, where every word can be tapped to look it up or keep it.
struct PageWordsView: View {
    let page: PageText
    let title: String
    @ObservedObject private var saved = SavedWords.shared
    @State private var picked: (bubble: Int, piece: PageWords.Piece)?
    @State private var lookedUp: LookedUpWord?
    @State private var translation: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(page.bubbles.enumerated()), id: \.offset) { index, bubble in
                    VStack(alignment: .leading, spacing: 10) {
                        WrappingLayout {
                            ForEach(PageWords.split(bubble)) { piece in
                                if piece.isWord { button(piece, in: index) } else { Text(piece.text).foregroundStyle(.secondary) }
                            }
                        }
                        if let picked, picked.bubble == index { actions(for: picked.piece.text, in: bubble) }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Look up words")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SavedWordsView() } label: { Label("Saved words", systemImage: "character.book.closed") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $lookedUp) { DictionaryView(word: $0.id).ignoresSafeArea() }
        .modifier(PageTranslationModifier(text: $translation))
    }

    private func button(_ piece: PageWords.Piece, in bubble: Int) -> some View {
        let isPicked = picked?.bubble == bubble && picked?.piece == piece
        return Button {
            picked = isPicked ? nil : (bubble, piece)
        } label: {
            Text(piece.text)
                .font(.title3)
                .foregroundStyle(isPicked ? Color.white : saved.contains(piece.text) ? Color.accentColor : .primary)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(isPicked ? Color.accentColor : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func actions(for word: String, in sentence: String) -> some View {
        let reading = PageWords.reading(of: word, in: sentence)
        return VStack(alignment: .leading, spacing: 8) {
            if let reading { Text("\(word) · \(reading)").font(.headline) }
            HStack {
                Button("Dictionary") { lookedUp = LookedUpWord(id: word) }
                Button("Translate") { translation = word }
                Button(saved.contains(word) ? "Remove" : "Save") {
                    if saved.contains(word) {
                        saved.remove(word)
                    } else {
                        saved.add(word, reading: reading, sentence: sentence, title: title)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

struct LookedUpWord: Identifiable {
    let id: String
}

/// The system's own dictionaries.
struct DictionaryView: UIViewControllerRepresentable {
    let word: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController { UIReferenceLibraryViewController(term: word) }
    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}

/// The words kept from pages, with a file of them for flash cards.
struct SavedWordsView: View {
    @ObservedObject private var saved = SavedWords.shared
    @State private var lookedUp: LookedUpWord?

    var body: some View {
        let words = saved.words
        List {
            ForEach(words) { word in
                Button { lookedUp = LookedUpWord(id: word.word) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(word.word).font(.headline)
                            if let reading = word.reading { Text(reading).foregroundStyle(.secondary) }
                        }
                        Text(word.sentence).font(.callout).lineLimit(3)
                        Text(word.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityHint("Opens the dictionary")
            }
            .onDelete { rows in rows.map { words[$0].word }.forEach { saved.remove($0) } }
        }
        .overlay {
            if words.isEmpty {
                ContentUnavailableView("No saved words", systemImage: "character.book.closed",
                                       description: Text("While reading, open the page tools and tap Look up words."))
            }
        }
        .navigationTitle("Saved words")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !words.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: WordFile(text: SavedWords.table(words)), preview: SharePreview("Saved words")) {
                        Label("Export for flash cards", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(item: $lookedUp) { DictionaryView(word: $0.id).ignoresSafeArea() }
    }
}

struct WordFile: Transferable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .tabSeparatedText) { Data($0.text.utf8) }
            .suggestedFileName("Kotatsu words.tsv")
    }
}

/// Puts its views next to each other and goes on below when a line is full.
struct WrappingLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return Self.arrange(sizes, width: proposal.width ?? .infinity, spacing: spacing).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        for (index, place) in Self.arrange(sizes, width: bounds.width, spacing: spacing).places.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y),
                                  proposal: ProposedViewSize(width: min(sizes[index].width, bounds.width), height: sizes[index].height))
        }
    }

    static func arrange(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> (places: [CGPoint], size: CGSize) {
        var places: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                (x, y, lineHeight) = (0, y + lineHeight + spacing, 0)
            }
            places.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (places, CGSize(width: min(widest, width), height: y + lineHeight))
    }
}
