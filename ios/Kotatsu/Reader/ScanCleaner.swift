import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Makes yellowed or washed-out black-and-white scans easier to read: white paper, black ink. Colour pages stay as they are.
enum ScanCleaner {
    /// Without colour management, so the numbers measured on the page are the ones the filter works with.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    struct Levels: Equatable { var black, white: Int }

    static func clean(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage, let pixels = smallCopy(of: cgImage), let levels = levels(pixels: pixels) else { return image }
        let input = CIImage(cgImage: cgImage, options: [.colorSpace: NSNull()])
        let gain = 255 / CGFloat(levels.white - levels.black)
        let grey = CIVector(x: 0.299 * gain, y: 0.587 * gain, z: 0.114 * gain, w: 0)
        let shift = -CGFloat(levels.black) / 255 * gain
        let filter = CIFilter.colorMatrix()
        filter.inputImage = input
        filter.rVector = grey
        filter.gVector = grey
        filter.bVector = grey
        filter.biasVector = CIVector(x: shift, y: shift, z: shift, w: 0)
        guard let output = filter.outputImage,
              let result = context.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else { return image }
        return UIImage(cgImage: result, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Where ink and paper are on a page of RGBA bytes. Nil for colour pages, dark pages without paper, and pages that are fine already.
    static func levels(pixels: [UInt8]) -> Levels? {
        let count = pixels.count / 4
        guard count > 0 else { return nil }
        var channels = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        var grey = [Int](repeating: 0, count: 256)
        for i in 0..<count {
            let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
            channels[0][r] += 1
            channels[1][g] += 1
            channels[2][b] += 1
            grey[(r * 299 + g * 587 + b * 114) / 1000] += 1
        }
        func level(_ histogram: [Int], share: Double) -> Int {
            var left = Int(Double(count) * share)
            for (value, amount) in histogram.enumerated() {
                left -= amount
                if left < 0 { return value }
            }
            return 255
        }
        let white = level(grey, share: 0.95), black = min(level(grey, share: 0.02), 90)
        guard white >= 160, white - black >= 80, white < 248 || black > 24 else { return nil }

        // Yellow paper isn't colour: compare every pixel with the paper.
        let paper = channels.map { max(level($0, share: 0.95), 1) }
        var coloured = 0
        for i in 0..<count {
            let parts = (0..<3).map { min(255, Int(pixels[i * 4 + $0]) * 255 / paper[$0]) }
            if parts.max()! - parts.min()! > 48 { coloured += 1 }
        }
        guard coloured * 50 < count else { return nil }
        // A little below the paper's own shade, so its grain turns white too.
        return Levels(black: black, white: max(white - 6, black + 1))
    }

    private static func smallCopy(of image: CGImage) -> [UInt8]? {
        let scale = min(1, 240 / Double(max(image.width, image.height)))
        let width = max(Int(Double(image.width) * scale), 4), height = max(Int(Double(image.height) * scale), 4)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
