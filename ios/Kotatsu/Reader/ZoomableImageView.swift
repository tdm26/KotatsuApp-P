import SwiftUI
import UIKit

/// Zoom that carries over from page to page.
struct PageZoom {
    var scale: CGFloat
    /// Pages read from right to left start in their right corner.
    var fromRight: Bool
    var onChange: (CGFloat) -> Void
}

/// Where a page stands in its half of the screen: two pages side by side meet in the middle, like in a book.
enum PageSide: Equatable {
    case left, middle, right

    /// The picture as large as it fits.
    func frame(image: CGSize, in view: CGSize) -> CGRect {
        guard self != .middle, image.width > 0, image.height > 0, view.width > 0, view.height > 0 else { return CGRect(origin: .zero, size: view) }
        let scale = min(view.width / image.width, view.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: self == .left ? 0 : view.width - size.width, y: (view.height - size.height) / 2, width: size.width, height: size.height)
    }
}

/// A pinch-to-zoom page (UIScrollView) that reports single taps with their horizontal position,
/// so the reader can turn pages by tapping the left or right side like on Android.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    /// The part of the image to zoom to, from 0 to 1; nil leaves the zoom to the reader.
    var focus: CGRect?
    var zoom: PageZoom?
    /// Opens a drawing across two pages as tall as an upright screen, at its right side when true. Nil shows all of it.
    var fillsFromRight: Bool?
    /// Makes a tall page as wide as a wide screen. The rest of it is below.
    var fillsWidth = false
    var side = PageSide.middle
    /// Told about the scroll view, to move down the page with a tap.
    var onScrollView: ((UIScrollView) -> Void)?
    /// Without it a tap doesn't have to wait for a second one.
    var zoomsOnDoubleTap = true
    var onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = ResizeAwareScrollView()
        scrollView.onResize = { [weak coordinator = context.coordinator] in
            coordinator?.showFocus(in: $0, animated: false)
            coordinator?.fillWidePage(in: $0)
            coordinator?.showKeptZoom(in: $0)
        }
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        let stage = PageStage(picture: imageView)
        stage.side = side
        stage.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stage)
        NSLayoutConstraint.activate([
            stage.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stage.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stage.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stage.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            stage.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.imageView = imageView
        context.coordinator.stage = stage

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.isEnabled = zoomsOnDoubleTap
        scrollView.addGestureRecognizer(doubleTap)
        context.coordinator.doubleTap = doubleTap

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.doubleTap?.isEnabled = zoomsOnDoubleTap
        var isNew = context.coordinator.fillsFromRight != fillsFromRight
        context.coordinator.fillsFromRight = fillsFromRight
        if context.coordinator.fillsWidth != fillsWidth {
            context.coordinator.fillsWidth = fillsWidth
            isNew = true
        }
        context.coordinator.stage?.side = side
        onScrollView?(scrollView)
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
            context.coordinator.stage?.setNeedsLayout()
            scrollView.zoomScale = 1
            context.coordinator.focus = nil
            context.coordinator.shownZoom = 1
            isNew = true
        }
        if isNew { context.coordinator.fillWidePage(in: scrollView) }
        context.coordinator.zoom = zoom
        context.coordinator.showKeptZoom(in: scrollView)
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            context.coordinator.showFocus(in: scrollView, animated: scrollView.window != nil && !UIAccessibility.isReduceMotionEnabled)
        }
    }

    /// The focus as a part of the view the image is fitted into, with a little room around it.
    static func target(for focus: CGRect, image: CGSize, view: CGSize) -> CGRect? {
        guard image.width > 0, image.height > 0, view.width > 0, view.height > 0 else { return nil }
        let scale = min(view.width / image.width, view.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        let part = CGRect(x: (view.width - size.width) / 2 + focus.minX * size.width, y: (view.height - size.height) / 2 + focus.minY * size.height,
                          width: focus.width * size.width, height: focus.height * size.height)
        return part.insetBy(dx: -part.width * 0.02, dy: -part.height * 0.02).intersection(CGRect(origin: .zero, size: view))
    }

    /// How far to zoom in for a wide picture to be as tall as an upright view.
    static func fillScale(image: CGSize, view: CGSize) -> CGFloat? {
        guard PageSpreads.isWide(image), image.height > 0, view.width > 0, view.height > view.width else { return nil }
        let scale = min(view.height / (view.width / image.width * image.height), 4)
        return scale > 1.05 ? scale : nil
    }

    /// How far to zoom in for a tall page to be as wide as a wide view.
    static func widthScale(image: CGSize, view: CGSize) -> CGFloat? {
        guard image.width > 0, image.height > 0, view.width > view.height, view.height > 0 else { return nil }
        let scale = min(view.width / (view.height / image.height * image.width), 4)
        return scale > 1.05 ? scale : nil
    }

    /// The empty bars left and right of the picture that needn't be scrolled to.
    static func sideBars(image: CGSize, view: CGSize, scale: CGFloat) -> CGFloat {
        guard image.width > 0, image.height > 0 else { return 0 }
        let width = min(view.width, view.height / image.height * image.width)
        return max(0, min((view.width - width) / 2 * scale, view.width * (scale - 1) / 2))
    }

    /// The side of the filled picture that is read first. It has no bars left and right, and equal ones above and below.
    static func fillOffset(view: CGSize, scale: CGFloat, fromRight: Bool) -> CGPoint {
        CGPoint(x: fromRight ? view.width * (scale - 1) : 0, y: view.height * (scale - 1) / 2)
    }

    /// Where a zoomed page starts: its first corner, without the empty bars around the picture.
    static func startOffset(image: CGSize, view: CGSize, scale: CGFloat, fromRight: Bool) -> CGPoint {
        guard let picture = target(for: CGRect(x: 0, y: 0, width: 1, height: 1), image: image, view: view) else { return .zero }
        func start(_ low: CGFloat, _ high: CGFloat, _ length: CGFloat, fromEnd: Bool) -> CGFloat {
            // A side that fits is centred.
            let offset = (high - low) * scale <= length ? (low + high) / 2 * scale - length / 2 : fromEnd ? high * scale - length : low * scale
            return min(max(offset, 0), length * scale - length)
        }
        return CGPoint(x: start(picture.minX, picture.maxX, view.width, fromEnd: fromRight), y: start(picture.minY, picture.maxY, view.height, fromEnd: false))
    }

    /// Fills the screen, or half of it, and puts the picture where it belongs in there. This is what gets zoomed.
    final class PageStage: UIView {
        private let picture: UIImageView
        var side = PageSide.middle {
            didSet { if side != oldValue { setNeedsLayout() } }
        }

        init(picture: UIImageView) {
            self.picture = picture
            super.init(frame: .zero)
            addSubview(picture)
        }

        required init?(coder: NSCoder) { fatalError("Not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            picture.frame = side.frame(image: picture.image?.size ?? .zero, in: bounds.size)
            picture.layer.minificationFilter = Self.filter(image: picture.image, in: picture.bounds.size, displayScale: traitCollection.displayScale)
        }

        /// The dots that make up grey in printed manga turn into a grid or waves when a page is shown much smaller than it is.
        /// Averaging first prevents that, but softens lines a little, so a page near its own size goes without.
        static func filter(image: UIImage?, in view: CGSize, displayScale: CGFloat) -> CALayerContentsFilter {
            guard let image, view.width > 0, view.height > 0 else { return .linear }
            let shrinks = max(image.size.width / view.width, image.size.height / view.height) * image.scale / max(displayScale, 1)
            return shrinks > 1.3 ? .trilinear : .linear
        }
    }

    /// Rotating or resizing moves the panel, so it has to be found again.
    private final class ResizeAwareScrollView: UIScrollView {
        var onResize: ((UIScrollView) -> Void)?
        private var lastSize: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            lastSize = bounds.size
            onResize?(self)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onTap: (CGPoint) -> Void
        weak var imageView: UIImageView?
        weak var stage: PageStage?
        var focus: CGRect?
        var zoom: PageZoom?
        /// The kept zoom this page already took over, or gave.
        var shownZoom: CGFloat = 1
        var fillsFromRight: Bool?
        var fillsWidth = false
        weak var doubleTap: UITapGestureRecognizer?
        /// Zoomed in because it's wide, which says nothing about the pages after it.
        private var isFilled = false

        init(onTap: @escaping (CGPoint) -> Void) {
            self.onTap = onTap
        }

        func showFocus(in scrollView: UIScrollView, animated: Bool) {
            guard let image = imageView?.image else { return }
            guard let focus else {
                if scrollView.zoomScale != 1 { scrollView.setZoomScale(1, animated: animated) }
                return
            }
            guard let target = ZoomableImageView.target(for: focus, image: image.size, view: scrollView.bounds.size) else { return }
            scrollView.zoom(to: target, animated: animated)
        }

        func fillWidePage(in scrollView: UIScrollView) {
            if isFilled {
                isFilled = false
                shownZoom = 1
                scrollView.setZoomScale(1, animated: false)
            }
            if fillsWidth, focus == nil, let image = imageView?.image, let scale = ZoomableImageView.widthScale(image: image.size, view: scrollView.bounds.size) {
                isFilled = true
                scrollView.layoutIfNeeded()
                scrollView.setZoomScale(scale, animated: false)
                leaveOutBars(in: scrollView)
                scrollView.contentOffset = CGPoint(x: scrollView.bounds.width * (scale - 1) / 2, y: 0)
                return
            }
            leaveOutBars(in: scrollView)
            guard let fillsFromRight, focus == nil, let image = imageView?.image,
                  let scale = ZoomableImageView.fillScale(image: image.size, view: scrollView.bounds.size) else { return }
            isFilled = true
            scrollView.layoutIfNeeded()
            scrollView.setZoomScale(scale, animated: false)
            scrollView.contentOffset = ZoomableImageView.fillOffset(view: scrollView.bounds.size, scale: scale, fromRight: fillsFromRight)
        }

        /// Zooms in as far as the page before, once; after that the page is free to be zoomed.
        func showKeptZoom(in scrollView: UIScrollView) {
            guard let zoom, focus == nil, !isFilled, let image = imageView?.image, scrollView.bounds.width > 0, zoom.scale != shownZoom else { return }
            shownZoom = zoom.scale
            scrollView.layoutIfNeeded()
            scrollView.setZoomScale(zoom.scale, animated: false)
            guard zoom.scale > 1 else { return }
            scrollView.contentOffset = ZoomableImageView.startOffset(image: image.size, view: scrollView.bounds.size, scale: zoom.scale, fromRight: zoom.fromRight)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            // Only what the reader did on the page they see; pages next to it follow.
            guard let zoom, focus == nil, !isFilled, scrollView.window != nil, scale != shownZoom else { return }
            shownZoom = scale
            DispatchQueue.main.async { zoom.onChange(scale) }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { leaveOutBars(in: scrollView) }

        /// Swiping sideways turns the page right away, instead of going through the bars first.
        private func leaveOutBars(in scrollView: UIScrollView) {
            var bars: CGFloat = 0
            if fillsWidth, let image = imageView?.image {
                bars = ZoomableImageView.sideBars(image: image.size, view: scrollView.bounds.size, scale: scrollView.zoomScale)
            }
            let inset = UIEdgeInsets(top: 0, left: -bars, bottom: 0, right: -bars)
            if scrollView.contentInset != inset { scrollView.contentInset = inset }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { stage ?? imageView }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 0, view.bounds.height > 0 else { return }
            let location = gesture.location(in: view)
            // Position on the visible screen area, even when zoomed in.
            onTap(CGPoint(x: (location.x - view.bounds.minX) / view.bounds.width,
                          y: (location.y - view.bounds.minY) / view.bounds.height))
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView = gesture.view as? UIScrollView else { return }
            if scrollView.zoomScale > 1.01 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: viewForZooming(in: scrollView))
                let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
                scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
