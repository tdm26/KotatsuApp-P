import SwiftUI
import UIKit

/// The wheel of a mouse turns pages that lie side by side: those only move by a swipe, which a wheel can't do.
struct WheelTurns: UIViewRepresentable {
    let turn: (_ forward: Bool) -> Void

    func makeUIView(context: Context) -> WheelListener { WheelListener() }
    func updateUIView(_ view: WheelListener, context: Context) { view.turn = turn }
    static func dismantleUIView(_ view: WheelListener, coordinator: ()) { view.detach() }
}

final class WheelListener: UIView, UIGestureRecognizerDelegate {
    var turn: (Bool) -> Void = { _ in }
    private lazy var wheel: UIPanGestureRecognizer = {
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(moved(_:)))
        // A wheel with steps. Trackpads swipe the pages already.
        wheel.allowedScrollTypesMask = .discrete
        wheel.delegate = self
        wheel.cancelsTouchesInView = false
        return wheel
    }()
    private var turnedAt: TimeInterval = 0

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        // The pages lie beside this view, not in it, so it listens to the whole window.
        window?.addGestureRecognizer(wheel)
    }

    func detach() { wheel.view?.removeGestureRecognizer(wheel) }

    @objc private func moved(_ wheel: UIPanGestureRecognizer) {
        guard wheel.state == .began || wheel.state == .changed, let window = wheel.view,
              let forward = Self.direction(wheel.translation(in: window), sinceLast: CACurrentMediaTime() - turnedAt) else { return }
        wheel.setTranslation(.zero, in: window)
        // A zoomed page, or one wider than the screen is high, scrolls to its end first.
        var view = window.hitTest(wheel.location(in: window), with: nil)
        while let current = view {
            if let page = current as? UIScrollView, page.isScrollEnabled,
               Self.canScroll(forward: forward, offset: page.contentOffset.y, height: page.bounds.height, content: page.contentSize.height) { return }
            view = current.superview
        }
        turnedAt = CACurrentMediaTime()
        turn(forward)
    }

    /// Nil for a nudge, a sideways wheel, or one that is still turning the last page.
    nonisolated static func direction(_ moved: CGPoint, sinceLast seconds: TimeInterval) -> Bool? {
        guard abs(moved.y) >= 4, abs(moved.y) > abs(moved.x), seconds >= 0.25 else { return nil }
        return moved.y < 0
    }

    nonisolated static func canScroll(forward: Bool, offset: CGFloat, height: CGFloat, content: CGFloat) -> Bool {
        forward ? offset < content - height - 2 : content > height + 2 && offset > 2
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool { event.type == .scroll }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
