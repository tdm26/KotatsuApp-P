import UIKit
import XCTest
@testable import Kotatsu

@MainActor
final class FillWidthTests: XCTestCase {
    func testATapGoesDownThePageBeforeTurningIt() {
        // A page of 2000 points on a screen of 800.
        XCTAssertEqual(PageScroller.target(from: 0, forward: true, height: 800, content: 2000), 640)
        XCTAssertEqual(PageScroller.target(from: 640, forward: true, height: 800, content: 2000), 1200)
        XCTAssertNil(PageScroller.target(from: 1200, forward: true, height: 800, content: 2000))
        XCTAssertEqual(PageScroller.target(from: 1200, forward: false, height: 800, content: 2000), 560)
        XCTAssertEqual(PageScroller.target(from: 560, forward: false, height: 800, content: 2000), 0)
        XCTAssertNil(PageScroller.target(from: 0, forward: false, height: 800, content: 2000))
        XCTAssertNil(PageScroller.target(from: 0, forward: true, height: 800, content: 800))
    }

    func testTwoPagesMeetInTheMiddle() {
        let half = CGSize(width: 400, height: 300), page = CGSize(width: 100, height: 150)
        XCTAssertEqual(PageSide.right.frame(image: page, in: half), CGRect(x: 200, y: 0, width: 200, height: 300))
        XCTAssertEqual(PageSide.left.frame(image: page, in: half), CGRect(x: 0, y: 0, width: 200, height: 300))
        XCTAssertEqual(PageSide.middle.frame(image: page, in: half), CGRect(origin: .zero, size: half))
    }

    func testFillingTheWidthGoesBeforePairsFromTheScreenShape() {
        let wide = CGSize(width: 844, height: 390)
        XCTAssertTrue(PageSpreads.areShown(book: true, mode: .landscape, size: wide, fillsWidth: false))
        XCTAssertFalse(PageSpreads.areShown(book: true, mode: .landscape, size: wide, fillsWidth: true))
        XCTAssertTrue(PageSpreads.areShown(book: false, mode: .always, size: wide, fillsWidth: true))
        XCTAssertFalse(PageSpreads.areShown(book: false, mode: .off, size: wide, fillsWidth: false))
    }

    func testACategoryHasItsOwnReadingMode() throws {
        let settings = ReaderSettingsStore(defaults: try XCTUnwrap(UserDefaults(suiteName: "modes-\(UUID().uuidString)")))
        let manga = UUID(), webtoons = UUID()
        settings.defaultMode = .leftToRight
        settings.setMode(.rightToLeft, forCategory: manga)
        XCTAssertEqual(settings.mode(for: "a", categories: [webtoons, manga]), .rightToLeft)
        XCTAssertEqual(settings.mode(for: "a", tags: ["Manhwa"], categories: [manga]), .rightToLeft)
        XCTAssertEqual(settings.mode(for: "a", categories: [webtoons]), .leftToRight)
        settings.setMode(.vertical, for: "a")
        XCTAssertEqual(settings.mode(for: "a", categories: [manga]), .vertical)
        settings.setMode(nil, forCategory: manga)
        XCTAssertEqual(settings.mode(for: "b", categories: [manga]), .leftToRight)
    }

    func testATallPageStartsAtItsTopWithoutTheBars() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { _ in }
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        scrollView.maximumZoomScale = 4
        let imageView = UIImageView(image: image)
        imageView.frame = scrollView.bounds
        scrollView.addSubview(imageView)
        scrollView.contentSize = scrollView.bounds.size
        let coordinator = ZoomableImageView.Coordinator { _ in }
        scrollView.delegate = coordinator
        coordinator.imageView = imageView
        coordinator.fillsWidth = true
        coordinator.fillWidePage(in: scrollView)
        XCTAssertEqual(scrollView.zoomScale, 3, accuracy: 0.01)
        XCTAssertEqual(scrollView.contentOffset.x, 300, accuracy: 1)
        XCTAssertEqual(scrollView.contentOffset.y, 0, accuracy: 1)
        XCTAssertEqual(scrollView.contentInset.left, -300, accuracy: 1)
        // Turned upright, it's a whole page again.
        scrollView.frame = CGRect(x: 0, y: 0, width: 200, height: 300)
        coordinator.fillWidePage(in: scrollView)
        XCTAssertEqual(scrollView.zoomScale, 1, accuracy: 0.01)
        XCTAssertEqual(scrollView.contentInset.left, 0, accuracy: 1)
    }

    /// Grey made of dots has to stay an even grey when the page is shown smaller.
    @MainActor
    func testDottedGreyStaysEvenWhenAPageIsSmall() async throws {
        let side = 1200
        var dots = [UInt8](repeating: 255, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let u = Double(x + y) / 2.0.squareRoot() / 4, v = Double(y - x) / 2.0.squareRoot() / 4
                let wave = (cos(2 * Double.pi * u) + cos(2 * Double.pi * v)) / 4 + 0.5
                dots[y * side + x] = UInt8(min(max((wave - 0.25) * 600, 0), 255))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(dots) as CFData))
        let page = UIImage(cgImage: try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                                          bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let scale = window.traitCollection.displayScale
        let picture = UIImageView(image: page)
        picture.contentMode = .scaleAspectFit
        let stage = ZoomableImageView.PageStage(picture: picture)
        let length = (CGFloat(side) / 2.7 / scale).rounded()
        stage.frame = CGRect(x: 20, y: 120, width: length, height: length)
        window.rootViewController?.view.addSubview(stage)
        stage.layoutIfNeeded()
        XCTAssertEqual(picture.layer.minificationFilter, .trilinear)

        /// How much the grey differs from place to place.
        func unevenness() async throws -> Double {
            try await Task.sleep(nanoseconds: 500_000_000)
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            let shot = UIGraphicsImageRenderer(bounds: stage.frame.insetBy(dx: 8, dy: 8), format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let drawn = try XCTUnwrap(shot.cgImage)
            let block = 16, columns = drawn.width / block, rows = drawn.height / block
            let context = try XCTUnwrap(CGContext(data: nil, width: columns * block, height: rows * block, bitsPerComponent: 8, bytesPerRow: columns * block,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(drawn, in: CGRect(x: 0, y: 0, width: drawn.width, height: drawn.height))
            let grey = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var means: [Double] = []
            for row in 0..<rows {
                for column in 0..<columns {
                    var sum = 0
                    for y in 0..<block { for x in 0..<block { sum += Int(grey[(row * block + y) * columns * block + column * block + x]) } }
                    means.append(Double(sum) / Double(block * block))
                }
            }
            let mean = means.reduce(0, +) / Double(means.count)
            XCTAssertGreaterThan(mean, 20)
            XCTAssertLessThan(mean, 235)
            return (means.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(means.count)).squareRoot()
        }
        let even = try await unevenness()
        picture.layer.minificationFilter = .linear
        let uneven = try await unevenness()
        print("DOTS even \(even) uneven \(uneven)")
        XCTAssertLessThan(even, 2)
        XCTAssertGreaterThan(uneven, even * 2)
    }

    @MainActor
    func testPagesNearTheirOwnSizeStaySharp() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let page = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1800), format: format).image { _ in }
        func filter(_ width: CGFloat) -> CALayerContentsFilter {
            ZoomableImageView.PageStage.filter(image: page, in: CGSize(width: width, height: width * 1.5), displayScale: 3)
        }
        XCTAssertEqual(filter(393), .linear)
        XCTAssertEqual(filter(196), .trilinear)
    }
}
