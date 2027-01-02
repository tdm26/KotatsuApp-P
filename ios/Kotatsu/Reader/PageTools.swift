import SwiftUI
#if !targetEnvironment(macCatalyst)
import Translation
#endif
import UIKit
import Vision

/// Reads the text on a page with on-device text recognition (for translating raw chapters).
enum PageTextRecognizer {
    /// Languages raws usually come in, plus English.
    static let languages = ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "en-US"]

    /// The page's text in reading order, a paragraph for each bubble.
    static func text(in image: UIImage, rightToLeft: Bool) async throws -> String {
        try await bubbles(in: image, rightToLeft: rightToLeft).map(\.text).joined(separator: "\n\n")
    }

    /// The speech bubbles of a page in reading order.
    static func bubbles(in image: UIImage, rightToLeft: Bool) async throws -> [SpeechBubble] {
        guard let cgImage = image.cgImage else { return [] }
        return try await Task.detached(priority: .userInitiated) {
            let isStrip = cgImage.height > cgImage.width * 5 / 2
            let panels = isStrip ? PanelFinder.wholePage : PanelFinder.panels(in: cgImage, rightToLeft: rightToLeft)
            var lines = try Self.lines(in: cgImage)
            if !isStrip { lines = TextColumns.merged(lines, (try? TextColumns.read(in: cgImage, besides: lines)) ?? []) }
            return SpeechBubbles.make(lines, panels: panels, rightToLeft: rightToLeft)
        }.value
    }

    private static func lines(in image: CGImage) throws -> [SpeechBubbles.Line] {
        let height = CGFloat(image.height)
        return try tiles(width: image.width, height: image.height).flatMap { tile -> [SpeechBubbles.Line] in
            let area = CGRect(x: 0, y: tile.lowerBound, width: image.width, height: tile.count)
            guard let part = image.cropping(to: area) else { return [] }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            if let supported = try? request.supportedRecognitionLanguages() {
                request.recognitionLanguages = languages.filter { supported.contains($0) }
            }
            try VNImageRequestHandler(cgImage: part, orientation: .up).perform([request])
            return (request.results ?? []).compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                // Vision's boxes start at the bottom left of the part.
                let box = observation.boundingBox
                let top = (area.minY + (1 - box.maxY) * area.height) / height
                let isColumn = text.count > 1 && box.height * area.height > box.width * area.width * 1.5
                let line = SpeechBubbles.Line(text: text, box: CGRect(x: box.minX, y: top, width: box.width, height: box.height * area.height / height), isColumn: isColumn)
                return owner(of: line.box.midY * height, width: image.width, height: image.height) == tile ? line : nil
            }
        }
    }

    /// A long strip is read in parts, because its text would be too small in one go. Parts overlap, so a line is whole in one of them.
    static func tiles(width: Int, height: Int) -> [Range<Int>] {
        guard width > 0, height > width * 5 / 2 else { return [0..<max(height, 0)] }
        let step = width * 3 / 2
        return stride(from: 0, to: height, by: step).map { start in max(start - width / 4, 0)..<min(start + step + width / 4, height) }
    }

    /// The part that keeps a line at this height; the others leave it out.
    static func owner(of y: CGFloat, width: Int, height: Int) -> Range<Int> {
        let all = tiles(width: width, height: height)
        guard all.count > 1 else { return all[0] }
        return all[min(max(Int(y) / (width * 3 / 2), 0), all.count - 1)]
    }
}

/// Shows Apple's translation sheet for a page's text (iOS 17.4 and later; translation runs on the phone).
struct PageTranslationModifier: ViewModifier {
    @Binding var text: String?

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        // Apple's translation sheet isn't offered on the Mac: show the text so it can be copied.
        textSheet(content)
        #else
        if #available(iOS 17.4, *) {
            content.translationPresentation(
                isPresented: Binding(get: { text != nil }, set: { if !$0 { text = nil } }),
                text: text ?? ""
            )
        } else {
            textSheet(content)
        }
        #endif
    }

    private func textSheet(_ content: Content) -> some View {
            content.sheet(isPresented: Binding(get: { text != nil }, set: { if !$0 { text = nil } })) {
                NavigationStack {
                    ScrollView { Text(text ?? "").textSelection(.enabled).padding() }
                        .navigationTitle("Text on this page")
                        .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium, .large])
            }
    }
}

/// The system share sheet for a page image.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// One image to share, so it can drive `.sheet(item:)`.
struct SharedPage: Identifiable {
    let id = UUID()
    let image: UIImage
}
