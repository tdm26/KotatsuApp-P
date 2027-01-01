import UIKit

/// Notices when the first or last page is pulled past its edge and let go, to go to the chapter before or after.
@MainActor
final class PullBack: NSObject {
    enum Edge { case top, bottom, left, right }

    var onPull: () -> Void = {}
    private weak var scrollView: UIScrollView?
    private var edge = Edge.top

    func attach(to scrollView: UIScrollView, edge: Edge) {
        self.edge = edge
        guard self.scrollView !== scrollView else { return }
        self.scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
        self.scrollView = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .ended, let scrollView else { return }
        let inset = scrollView.adjustedContentInset
        if Self.isFarEnough(edge, offset: scrollView.contentOffset, size: scrollView.bounds.size, content: scrollView.contentSize, inset: inset) { onPull() }
    }

    /// The page follows a finger past the edge only about half the way, so this is a deliberate pull.
    nonisolated static func isFarEnough(_ edge: Edge, offset: CGPoint, size: CGSize, content: CGSize, inset: UIEdgeInsets) -> Bool {
        let past: CGFloat
        switch edge {
        case .top: past = -inset.top - offset.y
        case .bottom: past = offset.y - max(content.height + inset.bottom - size.height, -inset.top)
        case .left: past = -inset.left - offset.x
        case .right: past = offset.x - max(content.width + inset.right - size.width, -inset.left)
        }
        return past >= 70
    }
}
