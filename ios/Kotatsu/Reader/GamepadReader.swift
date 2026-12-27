import GameController
import SwiftUI

/// A button on a game controller.
enum GamepadButton: CaseIterable {
    case left, right, up, down, a, b, x, y, leftShoulder, rightShoulder, leftTrigger, rightTrigger

    /// What the button does in the reader, in terms of the keyboard's keys.
    func action(in mode: ReaderMode) -> ReaderKeyAction {
        switch self {
        case .left: return .left
        case .right: return .right
        case .up: return .up
        case .down: return .down
        case .a, .rightShoulder: return .space
        // Up goes back a page, but only a little in a webtoon; left goes back a whole screen there.
        case .leftShoulder: return mode == .webtoon ? .left : .up
        case .b: return .close
        case .x: return .bookmark
        case .y: return .controls
        case .leftTrigger: return .previousChapter
        case .rightTrigger: return .nextChapter
        }
    }

    /// Whether holding the button keeps moving, as in a webtoon.
    func repeats(in mode: ReaderMode) -> Bool { mode == .webtoon && (self == .up || self == .down) }
}

/// Lets a connected game controller turn pages while the reader is open.
@MainActor
final class GamepadListener: ObservableObject {
    var onPress: (GamepadButton) -> Void = { _ in }
    var repeats: (GamepadButton) -> Bool = { _ in false }
    private var observer: NSObjectProtocol?
    private var held: [GamepadButton: Task<Void, Never>] = [:]

    func start() {
        GCController.controllers().forEach(listen)
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { GCController.controllers().forEach { self?.listen($0) } }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        held.values.forEach { $0.cancel() }
        held = [:]
        for controller in GCController.controllers() {
            Self.buttons(of: controller).forEach { $0.1.pressedChangedHandler = nil }
        }
    }

    private func listen(_ controller: GCController) {
        for (button, input) in Self.buttons(of: controller) {
            input.pressedChangedHandler = { [weak self] _, _, isPressed in
                // Controllers answer on the main queue unless told otherwise.
                MainActor.assumeIsolated { self?.changed(button, isPressed: isPressed) }
            }
        }
    }

    private func changed(_ button: GamepadButton, isPressed: Bool) {
        held.removeValue(forKey: button)?.cancel()
        guard isPressed else { return }
        onPress(button)
        guard repeats(button) else { return }
        held[button] = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, let self else { return }
                self.onPress(button)
            }
        }
    }

    /// The left stick works like the direction buttons. Small remotes have only those, A and X.
    private static func buttons(of controller: GCController) -> [(GamepadButton, GCControllerButtonInput)] {
        func directions(_ pad: GCControllerDirectionPad) -> [(GamepadButton, GCControllerButtonInput)] {
            [(.left, pad.left), (.right, pad.right), (.up, pad.up), (.down, pad.down)]
        }
        if let pad = controller.extendedGamepad {
            return directions(pad.dpad) + directions(pad.leftThumbstick) + [
                (.a, pad.buttonA), (.b, pad.buttonB), (.x, pad.buttonX), (.y, pad.buttonY),
                (.leftShoulder, pad.leftShoulder), (.rightShoulder, pad.rightShoulder),
                (.leftTrigger, pad.leftTrigger), (.rightTrigger, pad.rightTrigger)
            ]
        }
        guard let pad = controller.microGamepad else { return [] }
        return directions(pad.dpad) + [(.a, pad.buttonA), (.x, pad.buttonX)]
    }
}

/// Listens to game controllers as long as it is on screen.
struct GamepadReader: View {
    let mode: ReaderMode
    let onAction: (ReaderKeyAction) -> Void
    @StateObject private var listener = GamepadListener()

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                connect(mode)
                listener.start()
            }
            .onChange(of: mode) { _, mode in connect(mode) }
            .onDisappear { listener.stop() }
    }

    private func connect(_ mode: ReaderMode) {
        listener.onPress = { onAction($0.action(in: mode)) }
        listener.repeats = { $0.repeats(in: mode) }
    }
}
