import SwiftUI

/// Apple Pencil: a double-tap turns the page and a squeeze goes back, unless double-taps are turned off in the iPad's settings.
struct PencilTurns: ViewModifier {
    let isEnabled: Bool
    let turn: (_ forward: Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 17.5, macCatalyst 17.5, *) {
            content.modifier(Listener(isEnabled: isEnabled, turn: turn))
        } else {
            content
        }
    }

    @available(iOS 17.5, macCatalyst 17.5, *)
    private struct Listener: ViewModifier {
        @Environment(\.preferredPencilDoubleTapAction) private var doubleTap
        @Environment(\.preferredPencilSqueezeAction) private var squeeze
        let isEnabled: Bool
        let turn: (Bool) -> Void

        func body(content: Content) -> some View {
            content
                .onPencilDoubleTap { _ in
                    if isEnabled, doubleTap != .ignore { turn(true) }
                }
                .onPencilSqueeze { phase in
                    if isEnabled, squeeze != .ignore, case .ended = phase { turn(false) }
                }
        }
    }
}
