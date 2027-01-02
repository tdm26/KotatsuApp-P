import UIKit

/// Moves down a page that fills the width of a wide screen, before the next page comes.
@MainActor
final class PageScroller {
    /// The pages on screen, and the ones next to them that are ready.
    private let views = NSMapTable<NSURL, UIScrollView>.strongToWeakObjects()

    func add(_ scrollView: UIScrollView, for page: URL) {
        views.setObject(scrollView, forKey: page as NSURL)
    }

    /// False when there's nothing more to see in that direction, so the page can be turned.
    func scroll(_ page: URL, forward: Bool) -> Bool {
        guard let scrollView = views.object(forKey: page as NSURL), scrollView.window != nil,
              let target = Self.target(from: scrollView.contentOffset.y, forward: forward, height: scrollView.bounds.height, content: scrollView.contentSize.height) else { return false }
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: !UIAccessibility.isReduceMotionEnabled)
        return true
    }

    /// Most of a screen further, so the last lines stay in view.
    nonisolated static func target(from offset: CGFloat, forward: Bool, height: CGFloat, content: CGFloat) -> CGFloat? {
        let end = content - height
        guard forward ? offset < end - 8 : offset > 8 else { return nil }
        let target = offset + height * (forward ? 0.8 : -0.8)
        // A last bit of only a few lines comes along right away.
        if forward { return target > end - height * 0.1 ? end : target }
        return target < height * 0.1 ? 0 : target
    }
}
