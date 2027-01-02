import SwiftUI
import UIKit

/// Pinch to zoom for the webtoon strip. The strip is drawn larger as a whole, so scrolling, taps and the page counter keep working.
@MainActor
final class StripZoom: NSObject, ObservableObject {
    nonisolated static let largest: CGFloat = 3

    /// How large the strip is drawn, and how far to the side it was dragged.
    struct Place: Equatable, Sendable {
        var scale: CGFloat = 1
        var x: CGFloat = 0

        /// The place after zooming, with what's under the fingers staying there. `point` is measured from the middle of the screen.
        func zoomed(to newScale: CGFloat, around point: CGFloat, width: CGFloat) -> Place {
            let newScale = min(max(newScale, 1), StripZoom.largest)
            return Place(scale: newScale, x: point - (point - x) * newScale / scale).kept(in: width)
        }

        /// Never past the sides of the strip.
        func kept(in width: CGFloat) -> Place {
            let room = max(0, width * (scale - 1) / 2)
            return Place(scale: scale, x: min(max(x, -room), room))
        }
    }

    @Published private(set) var place = Place()
    /// Moves the strip up or down near its ends, which would otherwise stay outside the screen.
    @Published private(set) var shift: CGFloat = 0

    private weak var scrollView: UIScrollView?
    private var observation: NSKeyValueObservation?
    private var pinch: UIPinchGestureRecognizer?
    private var pan: UIPanGestureRecognizer?
    private var startScale: CGFloat = 1
    private var lastCenter: CGPoint = .zero
    private var lastPan: CGFloat = 0
    /// The strip's size and insets before it was zoomed. Drawing it larger changes the real ones, and following those never comes to rest.
    private var rest = Rest()
    private var isShiftWaiting = false

    private struct Rest {
        var size: CGSize = .zero
        var inset: UIEdgeInsets = .zero
        var window: CGSize = .zero
    }
    /// Called when the strip is moved directly, which SwiftUI's scroll position doesn't see.
    var onMove: () -> Void = {}

    func attach(to scrollView: UIScrollView) {
        guard self.scrollView !== scrollView else { return }
        detach()
        self.scrollView = scrollView
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        for recognizer in [pinch, pan] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = recognizer === pinch
            scrollView.addGestureRecognizer(recognizer)
        }
        self.pinch = pinch
        self.pan = pan
        observation = scrollView.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scrolled() }
        }
    }

    private func detach() {
        for recognizer in [pinch, pan].compactMap({ $0 as UIGestureRecognizer? }) { scrollView?.removeGestureRecognizer(recognizer) }
        observation = nil
        place = Place()
        shift = 0
    }

    /// How far the strip moves so its first or last lines can be seen. `above` and `below` are what's left to scroll.
    nonisolated static func shift(scale: CGFloat, height: CGFloat, above: CGFloat, below: CGFloat) -> CGFloat {
        guard scale > 1 else { return 0 }
        let hidden = height * (1 - 1 / scale) / 2
        return (max(0, hidden - max(above, 0)) - max(0, hidden - max(below, 0))) * scale
    }

    /// Waits for the layout that may be going on: changing the strip in the middle of it would start it over and over.
    private func scrolled() {
        guard place.scale > 1, !isShiftWaiting else { return }
        isShiftWaiting = true
        DispatchQueue.main.async { [weak self] in
            self?.isShiftWaiting = false
            self?.updateShift()
        }
    }

    private func updateShift() {
        guard let scrollView else { return }
        // Turned or resized: start over at the normal size.
        if place.scale > 1, let window = scrollView.window, window.bounds.size != rest.window { place = Place() }
        let offset = scrollView.contentOffset.y
        let value = Self.shift(scale: place.scale, height: rest.size.height, above: offset + rest.inset.top,
                               below: scrollView.contentSize.height + rest.inset.bottom - rest.size.height - offset)
        if abs(value - shift) > 0.5 || (value == 0 && shift != 0) { shift = value }
    }

    /// Where the fingers are, measured from the middle of the screen.
    private func center(of recognizer: UIGestureRecognizer) -> CGPoint {
        guard let window = recognizer.view?.window else { return .zero }
        let point = recognizer.location(in: window)
        return CGPoint(x: point.x - window.bounds.midX, y: point.y - window.bounds.midY)
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard let scrollView else { return }
        switch recognizer.state {
        case .began:
            if place.scale == 1 {
                rest = Rest(size: scrollView.bounds.size, inset: scrollView.adjustedContentInset, window: scrollView.window?.bounds.size ?? .zero)
            }
            startScale = place.scale
            lastCenter = center(of: recognizer)
            // The strip follows the fingers from here, not the scroll view.
            scrollView.panGestureRecognizer.isEnabled = false
        case .changed:
            // With one finger left the middle jumps to it.
            guard recognizer.numberOfTouches != 1 else { return }
            let center = center(of: recognizer), old = place
            var new = old.zoomed(to: startScale * recognizer.scale, around: lastCenter.x, width: rest.size.width)
            new.x += center.x - lastCenter.x
            place = new.kept(in: rest.size.width)
            move(by: lastCenter.y * (1 / old.scale - 1 / new.scale) - (center.y - lastCenter.y) / new.scale)
            lastCenter = center
        case .ended, .cancelled, .failed:
            scrollView.panGestureRecognizer.isEnabled = true
            if place.scale < 1.08 { withAnimation(.easeOut(duration: 0.2)) { place = Place() } }
            updateShift()
        default:
            break
        }
    }

    private func move(by points: CGFloat) {
        guard let scrollView, points != 0 else { return updateShift() }
        onMove()
        let top = -rest.inset.top
        let bottom = max(top, scrollView.contentSize.height - rest.size.height + rest.inset.bottom)
        scrollView.contentOffset.y = min(max(scrollView.contentOffset.y + points, top), bottom)
        updateShift()
    }

    /// Sideways only: up and down is the scroll view's own.
    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        guard let scrollView, let window = scrollView.window, place.scale > 1 else { return }
        let x = recognizer.translation(in: window).x
        switch recognizer.state {
        case .began:
            lastPan = x
        case .changed:
            place = Place(scale: place.scale, x: place.x + x - lastPan).kept(in: rest.size.width)
            lastPan = x
        case .ended:
            let onward = Place(scale: place.scale, x: place.x + recognizer.velocity(in: window).x * 0.12).kept(in: rest.size.width)
            withAnimation(.easeOut(duration: 0.3)) { place = onward }
        default:
            break
        }
    }
}

extension StripZoom: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === scrollView?.panGestureRecognizer
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer !== pan || place.scale > 1
    }
}

/// Draws the strip at its zoom. On its own, so a pinch doesn't redraw the whole reader.
struct StripZoomed: ViewModifier {
    @ObservedObject var zoom: StripZoom

    func body(content: Content) -> some View {
        content
            .scaleEffect(zoom.place.scale)
            .offset(x: zoom.place.x, y: zoom.shift)
    }
}
