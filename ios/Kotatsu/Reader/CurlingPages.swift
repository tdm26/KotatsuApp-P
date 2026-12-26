import SwiftUI
import UIKit

/// How pages turn in the left-to-right and right-to-left modes.
enum PageTurnStyle: String, CaseIterable, Identifiable, Sendable {
    case slide, curl, instant

    var id: String { rawValue }
    var title: String {
        switch self {
        case .slide: return "Slide"
        case .curl: return "Curl, like paper"
        case .instant: return "No animation"
        }
    }
}

/// Pages that curl over like paper. `items` are the tags of the pages from left to right, so a right-to-left
/// comic passes them reversed and its spine is on the right.
struct CurlingPages<Content: View>: UIViewControllerRepresentable {
    let items: [Int]
    let selection: Int
    let spineOnRight: Bool
    /// The page underneath would show through without one.
    let background: Color
    let onSelect: (Int) -> Void
    @ViewBuilder let content: (Int) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let spine: UIPageViewController.SpineLocation = spineOnRight ? .max : .min
        let pages = UIPageViewController(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
                                         options: [.spineLocation: NSNumber(value: spine.rawValue)])
        pages.dataSource = context.coordinator
        pages.delegate = context.coordinator
        pages.view.backgroundColor = .clear
        // The reader has its own tap zones.
        for case let tap as UITapGestureRecognizer in pages.gestureRecognizers { tap.isEnabled = false }
        context.coordinator.show(selection, in: pages, animated: false)
        return pages
    }

    func updateUIViewController(_ pages: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.refresh(pages)
        context.coordinator.show(selection, in: pages, animated: context.transaction.animation != nil)
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: CurlingPages
        /// Changing pages in the middle of a turn confuses UIPageViewController, so that waits.
        private var isTurning = false

        init(_ parent: CurlingPages) { self.parent = parent }

        private final class PageHost: UIHostingController<AnyView> {
            var item = 0
        }

        private func host(_ item: Int) -> PageHost {
            let host = PageHost(rootView: AnyView(parent.content(item)))
            host.item = item
            host.safeAreaRegions = []
            host.view.backgroundColor = UIColor(parent.background)
            return host
        }

        private func shown(in pages: UIPageViewController) -> PageHost? {
            pages.viewControllers?.first as? PageHost
        }

        /// The page on screen follows changes such as its bookmark or the settings.
        func refresh(_ pages: UIPageViewController) {
            guard !isTurning, let host = shown(in: pages), parent.items.contains(host.item) else { return }
            host.rootView = AnyView(parent.content(host.item))
            host.view.backgroundColor = UIColor(parent.background)
        }

        func show(_ item: Int, in pages: UIPageViewController, animated: Bool) {
            let current = shown(in: pages)?.item
            guard !isTurning, current != item, let target = parent.items.firstIndex(of: item) else { return }
            let from = current.flatMap { parent.items.firstIndex(of: $0) }
            // Only a turn to the page next to it looks right; the slider and the page overview jump.
            guard animated, let from, abs(from - target) == 1 else {
                pages.setViewControllers([host(item)], direction: .forward, animated: false)
                return
            }
            isTurning = true
            pages.setViewControllers([host(item)], direction: target > from ? .forward : .reverse, animated: true) { [weak self, weak pages] _ in
                Task { @MainActor in
                    guard let self, let pages else { return }
                    self.isTurning = false
                    // Another tap may have asked for a page further on.
                    self.show(self.parent.selection, in: pages, animated: false)
                    self.refresh(pages)
                }
            }
        }

        private func neighbor(of controller: UIViewController, by step: Int) -> UIViewController? {
            guard let item = (controller as? PageHost)?.item,
                  let next = Self.neighbor(of: item, by: step, in: parent.items) else { return nil }
            return host(next)
        }

        nonisolated static func neighbor(of item: Int, by step: Int, in items: [Int]) -> Int? {
            guard let index = items.firstIndex(of: item), items.indices.contains(index + step) else { return nil }
            return items[index + step]
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            neighbor(of: controller, by: -1)
        }

        func pageViewController(_ pages: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            neighbor(of: controller, by: 1)
        }

        func pageViewController(_ pages: UIPageViewController, willTransitionTo pending: [UIViewController]) {
            isTurning = true
        }

        func pageViewController(_ pages: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            isTurning = false
            if completed, let item = shown(in: pages)?.item { parent.onSelect(item) }
        }
    }
}
