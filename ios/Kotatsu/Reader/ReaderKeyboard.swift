import SwiftUI

/// What a key does in the reader, for a Mac or an iPad with a keyboard.
enum ReaderKeyAction: CaseIterable {
    case left, right, up, down, space, nextChapter, previousChapter, bookmark, controls, close

    var shortcut: KeyboardShortcut {
        switch self {
        case .left: return KeyboardShortcut(.leftArrow, modifiers: [])
        case .right: return KeyboardShortcut(.rightArrow, modifiers: [])
        case .up: return KeyboardShortcut(.upArrow, modifiers: [])
        case .down: return KeyboardShortcut(.downArrow, modifiers: [])
        case .space: return KeyboardShortcut(.space, modifiers: [])
        case .nextChapter: return KeyboardShortcut("n", modifiers: [])
        case .previousChapter: return KeyboardShortcut("p", modifiers: [])
        case .bookmark: return KeyboardShortcut("b", modifiers: [])
        case .controls: return KeyboardShortcut("m", modifiers: [])
        case .close: return KeyboardShortcut(.escape, modifiers: [])
        }
    }

    var title: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .up: return "Up"
        case .down: return "Down"
        case .space: return "Forward"
        case .nextChapter: return "Next chapter"
        case .previousChapter: return "Previous chapter"
        case .bookmark: return "Bookmark page"
        case .controls: return "Show or hide the menu"
        case .close: return "Close reader"
        }
    }

    enum Movement: Equatable { case page(forward: Bool), scroll(Double) }

    /// How the arrow keys and space move through a chapter. Scroll amounts are parts of the screen height.
    func movement(in mode: ReaderMode) -> Movement? {
        if mode == .webtoon {
            switch self {
            case .down: return .scroll(0.35)
            case .up: return .scroll(-0.35)
            case .space, .right: return .scroll(0.85)
            case .left: return .scroll(-0.85)
            default: return nil
            }
        }
        switch self {
        case .down, .space: return .page(forward: true)
        case .up: return .page(forward: false)
        case .right: return .page(forward: mode != .rightToLeft)
        case .left: return .page(forward: mode == .rightToLeft)
        default: return nil
        }
    }
}

/// Invisible buttons that give the reader its keyboard shortcuts.
struct ReaderKeyboard: View {
    let onAction: (ReaderKeyAction) -> Void

    var body: some View {
        ZStack {
            ForEach(ReaderKeyAction.allCases, id: \.self) { action in
                Button(action.title) { onAction(action) }
                    .keyboardShortcut(action.shortcut)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 1, height: 1)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
