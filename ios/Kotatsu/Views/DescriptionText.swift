import NaturalLanguage
import SwiftUI

/// A title's description: tap to read all of it, or translate it when it's in another language than the phone.
struct DescriptionText: View {
    let text: String
    /// Whether links to titles on the app's sites open in the app.
    var opensTitles = false
    @EnvironmentObject private var registry: SourceRegistry
    @Environment(\.openScreen) private var openScreen
    @State private var formatted: AttributedString?
    @State private var isExpanded = false
    @State private var translating: String?
    @State private var language: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(formatted ?? AttributedString(text))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(isExpanded ? nil : 4)
                .onTapGesture { isExpanded.toggle() }
                .environment(\.openURL, OpenURLAction { url in
                    guard opensTitles, TitleLink.sites(for: url, in: registry.repositories).contains(where: { !$0.titleIDs(for: url).isEmpty }) else { return .systemAction }
                    openScreen(.link(url))
                    return .handled
                })
            // Apple's translation sheet isn't offered on the Mac.
            #if !targetEnvironment(macCatalyst)
            if #available(iOS 17.4, *), let language {
                Button {
                    translating = formatted.map { String($0.characters) } ?? text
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
            let formatted = DescriptionFormat.attributed(text)
            self.formatted = formatted
            language = Self.foreignLanguage(of: String(formatted.characters)).map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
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
