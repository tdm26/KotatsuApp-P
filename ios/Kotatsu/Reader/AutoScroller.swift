import SwiftUI
import UIKit

/// Port of Android's ScrollTimer: scrolls the webtoon strip at a steady speed, pauses while
/// the reader touches the screen, and reports when the end of the chapter is reached.
@MainActor
final class AutoScroller: ObservableObject {
    @Published private(set) var isRunning = false

    weak var scrollView: UIScrollView? {
        didSet { if let scrollView, scrollView !== oldValue { holdSensor.attach(to: scrollView) } }
    }
    /// Whether holding a finger near the top or bottom scrolls.
    var canHold = false
    /// Points per second while a finger is held on the screen; below zero goes up.
    private var holdSpeed: Double?
    private lazy var holdSensor = HoldSensor(owner: self)
    /// Points per second.
    var speed: Double = 120
    /// Called once the strip can't scroll further for a moment (the end of the chapter).
    var onReachedEnd: (() -> Void)?
    /// Asked every frame; false holds the scroll (a page on screen is still loading).
    var canAdvance: (@MainActor () -> Bool)?

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var fractional: Double = 0
    /// Eases in after a start or a touch, like Android's 0.35 s ramp.
    private var ramp: Double = 0
    private var pausedUntil: CFTimeInterval = 0
    private var blockedSeconds: Double = 0
    private let resumeDelay: CFTimeInterval = 1.5
    private let endDwell: Double = 2.0

    func toggle() { isRunning ? stop() : start() }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastTimestamp = 0
        ramp = 0
        blockedSeconds = 0
        startLink()
    }

    func stop() {
        isRunning = false
        holdSpeed = nil
        stopLink()
    }

    private func startLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkProxy(owner: self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Screens per second for a finger held at `height`, from 0 (top) to 1. Faster near the edges, and still in the middle.
    nonisolated static func holdSpeed(at height: Double) -> Double {
        if height < 0.3 { return -(0.5 + 1.5 * (0.3 - max(height, 0)) / 0.3) }
        return height > 0.6 ? 0.5 + 1.5 * (min(height, 1) - 0.6) / 0.4 : 0
    }

    fileprivate func hold(at height: Double) {
        guard let scrollView else { return }
        if holdSpeed == nil {
            lastTimestamp = 0
            ramp = 0
        }
        holdSpeed = Self.holdSpeed(at: height) * scrollView.bounds.height
        wasMovedByKeys = true
        startLink()
    }

    fileprivate func endHold() {
        guard holdSpeed != nil else { return }
        holdSpeed = nil
        pauseBriefly()
        if !isRunning { stopLink() }
    }

    /// Call after the user interacts (tap, slider) so scrolling waits before resuming.
    func pauseBriefly() {
        pausedUntil = CACurrentMediaTime() + resumeDelay
        ramp = 0
    }

    /// Keys move the scroll view directly, so the reader has to follow the page on screen itself.
    var wasMovedByKeys = false

    /// The last touch came while the strip was still gliding. A tap then only stops it.
    fileprivate(set) var touchStoppedStrip = false

    /// How far a tap scrolls a webtoon: `height` is where it was, from 0 (top) to 1. Nil in the middle, which shows the controls.
    nonisolated static func tapScroll(at height: Double) -> Double? {
        if height < 0.3 { return -0.8 }
        return height > 0.6 ? 0.8 : nil
    }

    /// Scrolls by a part of the screen's height, for taps, the arrow keys and space.
    func scroll(byScreens part: Double) {
        guard let scrollView else { return }
        pauseBriefly()
        wasMovedByKeys = true
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let target = min(max(scrollView.contentOffset.y + scrollView.bounds.height * part, top), bottom)
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: true)
    }

    /// Moves down without an animation, to get back to a place inside a page. Does nothing while a finger is on the screen.
    func jump(byPoints points: CGFloat) {
        guard let scrollView, !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating else { return }
        let top = -scrollView.adjustedContentInset.top
        let bottom = max(top, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        scrollView.contentOffset.y = min(max(scrollView.contentOffset.y + points, top), bottom)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard isRunning || holdSpeed != nil, let scrollView else { return }
        let now = link.timestamp
        defer { lastTimestamp = now }
        guard lastTimestamp > 0 else { return }
        let frame = min(max(now - lastTimestamp, 0), 0.1)
        if let holdSpeed {
            ramp = min(1, ramp + frame / 0.35)
            let top = -scrollView.adjustedContentInset.top
            let bottom = max(top, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            scrollView.contentOffset.y = min(max(scrollView.contentOffset.y + holdSpeed * ramp * frame, top), bottom)
            return
        }
        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming {
            pauseBriefly()
            return
        }
        guard now >= pausedUntil else { return }
        // Wait for pages on screen to load. Scrolling past a loading placeholder made the page
        // grow above the screen once it loaded, which looked like a jump ahead.
        if canAdvance?() == false {
            ramp = 0
            return
        }
        ramp = min(1, ramp + frame / 0.35)
        fractional += speed * ramp * frame
        let step = floor(fractional)
        fractional -= step
        guard step > 0 else { return }
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let current = scrollView.contentOffset.y
        if current >= maxY - 0.5 {
            blockedSeconds += frame
            if blockedSeconds >= endDwell {
                blockedSeconds = 0
                onReachedEnd?()
            }
            return
        }
        blockedSeconds = 0
        scrollView.contentOffset.y = min(maxY, current + step)
    }
}

/// Which webtoon pages are on screen and which have finished loading (or failed),
/// so auto-scroll waits for a page instead of running past its placeholder.
@MainActor
final class WebtoonStripState {
    private(set) var visible: Set<Int> = []
    private(set) var settled: Set<Int> = []
    /// The "End of chapter" panel is on screen.
    var isEndVisible = false

    func setVisible(_ page: Int, _ isVisible: Bool) {
        if isVisible { visible.insert(page) } else { visible.remove(page) }
    }

    func setSettled(_ page: Int, _ isSettled: Bool) {
        if isSettled { settled.insert(page) } else { settled.remove(page) }
    }

    var isWaitingForPages: Bool { !visible.isSubset(of: settled) }

    /// The last page has loaded and been scrolled past, so the chapter counts as read. The last page is often
    /// too short to ever reach the top of the screen, which is where the current page is normally measured.
    func hasReachedEnd(pageCount: Int) -> Bool {
        isEndVisible && !isWaitingForPages && settled.contains(pageCount - 1)
    }

    /// The page at the top of the screen, and how much of it is above the screen.
    struct TopSlice: Equatable {
        let percent: Int
        let height: CGFloat
        /// The page's width with the space beside it, which is the screen's.
        var width: CGFloat = 0
    }

    private(set) var topPage: Int?
    private(set) var top = TopSlice(percent: 0, height: 0)

    /// Where the top of the screen was: how far into which page.
    struct Place: Equatable {
        let page: Int
        let percent: Int
    }

    /// The newest place at each width the strip was shown at.
    private var places: [Int: Place] = [:]

    func setTop(_ page: Int, _ slice: TopSlice) {
        topPage = page
        top = slice
        places[Int(slice.width.rounded())] = Place(page: page, percent: slice.percent)
    }

    /// The last place while the strip had this width, such as before the phone was turned.
    func place(atWidth width: CGFloat) -> Place? { places[Int(width.rounded())] }

    /// The place inside `page` worth remembering; nil at its top, or when another page is on top.
    func offset(in page: Int) -> Double? {
        topPage == page && top.percent >= 3 ? Double(top.percent) / 100 : nil
    }

    func reset() {
        topPage = nil
        places = [:]
        isEndVisible = false
        visible = []
        settled = []
    }
}

/// Notices a finger held on the strip. Once it does, that finger neither drags nor taps.
@MainActor
private final class HoldSensor: NSObject, UIGestureRecognizerDelegate {
    private weak var owner: AutoScroller?
    private lazy var recognizer: UILongPressGestureRecognizer = {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(changed(_:)))
        recognizer.minimumPressDuration = 0.35
        recognizer.delegate = self
        return recognizer
    }()

    init(owner: AutoScroller) { self.owner = owner }

    func attach(to view: UIView) { view.addGestureRecognizer(recognizer) }

    private func height(of recognizer: UIGestureRecognizer) -> Double {
        guard let window = recognizer.view?.window else { return 0.5 }
        return recognizer.location(in: window).y / max(window.bounds.height, 1)
    }

    /// Asked when a finger comes down, before the strip has come to rest under it.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        owner?.touchStoppedStrip = (recognizer.view as? UIScrollView)?.isDecelerating == true
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        owner?.canHold == true && AutoScroller.holdSpeed(at: height(of: recognizer)) != 0
    }

    @objc private func changed(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed: owner?.hold(at: height(of: recognizer))
        default: owner?.endHold()
        }
    }
}

/// CADisplayLink retains its target; the proxy keeps the scroller from leaking.
private final class DisplayLinkProxy: NSObject {
    weak var owner: AutoScroller?
    init(owner: AutoScroller) { self.owner = owner }

    @MainActor @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.tick(link)
    }
}

/// Finds the UIScrollView behind a SwiftUI ScrollView so the auto-scroller can drive it.
struct ScrollViewLocator: UIViewRepresentable {
    let onFound: (UIScrollView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            var current: UIView? = uiView.superview
            while let view = current {
                if let scrollView = view as? UIScrollView {
                    onFound(scrollView)
                    return
                }
                current = view.superview
            }
        }
    }
}
