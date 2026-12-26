import NaturalLanguage
import SwiftUI

/// A title's description: tap to read all of it, or translate it when it's in another language than the phone.
struct DescriptionText: View {
    let text: String
    @State private var isExpanded = false
    @State private var translating: String?
    @State private var language: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(isExpanded ? nil : 4)
                .onTapGesture { isExpanded.toggle() }
            // Apple's translation sheet isn't offered on the Mac.
            #if !targetEnvironment(macCatalyst)
            if #available(iOS 17.4, *), let language {
                Button {
                    translating = text
                } label: {
                    Label("Translate from \(language)", systemImage: "translate")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .modifier(PageTranslationModifier(text: $translating))
            }
            #endif
        }
        .task(id: text) {
            language = Self.foreignLanguage(of: text).map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
        }
    }

    /// The code of the text's language when it isn't one of the phone's, and nil when that isn't clear.
    static func foreignLanguage(of text: String, known: [String] = Locale.preferredLanguages) -> String? {
        guard text.count >= 20 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.7 else { return nil }
        let code = base(best.key.rawValue)
        return known.contains { base($0) == code } ? nil : code
    }

    /// "pt" for "pt-BR".
    private static func base(_ language: String) -> String { String(language.prefix { $0 != "-" && $0 != "_" }) }
}
