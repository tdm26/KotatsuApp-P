import UIKit
import XCTest
@testable import Kotatsu

final class ScanCleanerTests: XCTestCase {
    private typealias Colour = (UInt8, UInt8, UInt8)

    /// A page of paper with a fifth of it covered in ink.
    private func page(paper: Colour, ink: Colour) -> [UInt8] {
        (0..<1000).flatMap { i -> [UInt8] in
            let c = i % 5 == 0 ? ink : paper
            return [c.0, c.1, c.2, 255]
        }
    }

    func testOnlyFadedBlackAndWhitePagesAreCleaned() throws {
        let yellowed = try XCTUnwrap(ScanCleaner.levels(pixels: page(paper: (225, 210, 170), ink: (60, 55, 45))))
        XCTAssertTrue((190...210).contains(yellowed.white), "\(yellowed)")
        XCTAssertTrue((50...60).contains(yellowed.black), "\(yellowed)")
        XCTAssertNil(ScanCleaner.levels(pixels: page(paper: (255, 255, 255), ink: (0, 0, 0))), "Fine already")
        XCTAssertNil(ScanCleaner.levels(pixels: page(paper: (230, 230, 230), ink: (200, 40, 40))), "In colour")
        XCTAssertNil(ScanCleaner.levels(pixels: page(paper: (70, 70, 70), ink: (10, 10, 10))), "A night scene")
        XCTAssertNil(ScanCleaner.levels(pixels: []))
    }

    func testPaperTurnsWhite() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 40, height: 40)
        let scan = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.88, green: 0.82, blue: 0.67, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.22, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 10))
        }
        let clean = try XCTUnwrap(ScanCleaner.clean(scan).cgImage)
        XCTAssertEqual(clean.width, 40)
        XCTAssertEqual(clean.height, 40)
        var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(clean, in: CGRect(origin: .zero, size: size))
        }
        let ink = Array(pixels[(5 * 40 + 20) * 4..<(5 * 40 + 20) * 4 + 3]), paper = Array(pixels[(30 * 40 + 20) * 4..<(30 * 40 + 20) * 4 + 3])
        XCTAssertTrue(paper.allSatisfy { $0 > 245 }, "\(paper)")
        XCTAssertTrue(ink.allSatisfy { $0 < 20 }, "\(ink)")
    }
}
