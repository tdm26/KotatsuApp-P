import SwiftUI
import UIKit

/// A pinch-to-zoom page (UIScrollView) that reports single taps with their horizontal position,
/// so the reader can turn pages by tapping the left or right side like on Android.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    /// The part of the image to zoom to, from 0 to 1; nil leaves the zoom to the reader.
    var focus: CGRect?
    var onTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = ResizeAwareScrollView()
        scrollView.onResize = { [weak coordinator = context.coordinator] in coordinator?.showFocus(in: $0, animated: false) }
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
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.onTap = onTap
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
            scrollView.zoomScale = 1
            context.coordinator.focus = nil
        }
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
        var focus: CGRect?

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

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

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
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
                scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
