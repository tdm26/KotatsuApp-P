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

    static func text(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { return "" }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            if let supported = try? request.supportedRecognitionLanguages() {
                request.recognitionLanguages = languages.filter { supported.contains($0) }
            }
            try VNImageRequestHandler(cgImage: cgImage, orientation: .up).perform([request])
            let observations = request.results ?? []
            return joinedLines(observations.compactMap { observation in
                observation.topCandidates(1).first.map { (text: $0.string, box: observation.boundingBox) }
            })
        }.value
    }

    /// Puts recognized lines in reading order: top to bottom, and lines close together
    /// (the same speech bubble) in one paragraph.
    static func joinedLines(_ lines: [(text: String, box: CGRect)]) -> String {
        // Vision's boxes start at the bottom left, so a higher maxY is nearer the top.
        let sorted = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { abs($0.box.maxY - $1.box.maxY) < 0.01 ? $0.box.minX < $1.box.minX : $0.box.maxY > $1.box.maxY }
        var paragraphs: [[String]] = []
        var previous: CGRect?
        for line in sorted {
            if let previous, previous.minY - line.box.maxY < max(previous.height, line.box.height) * 1.2, !paragraphs.isEmpty {
                paragraphs[paragraphs.count - 1].append(line.text)
            } else {
                paragraphs.append([line.text])
            }
            previous = line.box
        }
        return paragraphs.map { $0.joined(separator: " ") }.joined(separator: "\n\n")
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
