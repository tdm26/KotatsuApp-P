import SwiftUI

/// What can be done with the page on screen. All of it is in the reader's ⋯ menu, and up to three can be buttons in the bar.
enum ReaderTool: String, CaseIterable, Identifiable, Sendable {
    case bookmark, share, savePicture, cover, translate, bubbles, words, aloud, elsewhere, note

    static let most = 3
    static let usual: [ReaderTool] = [.bookmark]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bookmark: return "Bookmark this page"
        case .share: return "Share page"
        case .savePicture: return "Save page to Photos"
        case .cover: return "Use as cover"
        case .translate: return "Translate page"
        case .bubbles: return "Translate in the bubbles"
        case .words: return "Look up words"
        case .aloud: return "Read aloud"
        case .elsewhere: return "Read this chapter on another site"
        case .note: return "Bookmark with a note"
        }
    }

    var icon: String {
        switch self {
        case .bookmark: return "bookmark"
        case .share: return "square.and.arrow.up"
        case .savePicture: return "photo.badge.arrow.down"
        case .cover: return "book.closed"
        case .translate: return "translate"
        case .bubbles: return "text.bubble"
        case .words: return "character.book.closed"
        case .aloud: return "speaker.wave.2"
        case .elsewhere: return "arrow.triangle.swap"
        case .note: return "note.text"
        }
    }

    /// The saved choice. Nothing saved is the usual one; an empty choice stays empty.
    static func read(_ saved: [String]?) -> [ReaderTool] {
        guard let saved else { return usual }
        var seen = Set<ReaderTool>()
        return Array(saved.compactMap(ReaderTool.init(rawValue:)).filter { seen.insert($0).inserted }.prefix(most))
    }

    /// `tools` with one more or one less. A full bar stays as it is.
    static func toggled(_ tool: ReaderTool, in tools: [ReaderTool]) -> [ReaderTool] {
        if tools.contains(tool) { return tools.filter { $0 != tool } }
        return tools.count < most ? tools + [tool] : tools
    }
}

/// Reader settings > Buttons in the top bar.
struct ReaderToolsEditor: View {
    @EnvironmentObject private var settings: ReaderSettingsStore

    var body: some View {
        List {
            Section {
                ForEach(ReaderTool.allCases.filter { $0 != .bubbles || PageTranslator.isAvailable }) { tool in
                    let isOn = settings.barTools.contains(tool)
                    Button {
                        settings.barTools = ReaderTool.toggled(tool, in: settings.barTools)
                    } label: {
                        HStack {
                            Label(tool.title, systemImage: tool.icon)
                                .foregroundStyle(isOn || settings.barTools.count < ReaderTool.most ? Color.primary : Color.secondary)
                            Spacer()
                            if isOn { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(!isOn && settings.barTools.count >= ReaderTool.most)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            } footer: {
                Text("Pick up to three. They show in the order you pick them, next to the ⋯ menu, which always has all of them.")
            }
            Section {
                Button("Back to the usual button") { settings.barTools = ReaderTool.usual }
                    .disabled(settings.barTools == ReaderTool.usual)
            }
        }
        .navigationTitle("Buttons in the top bar")
        .navigationBarTitleDisplayMode(.inline)
    }
}
