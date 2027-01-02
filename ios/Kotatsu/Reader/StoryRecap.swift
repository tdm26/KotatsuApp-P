import SwiftUI
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A few sentences on what happened in the chapters read last, written by the phone's own language model
/// from the text on their pages. Nothing leaves the device.
enum StoryRecap {
    /// How far back it looks.
    static let pageCount = 60
    static let mostParts = 5

    typealias Writer = (_ instructions: String, _ prompt: String) async throws -> String

    /// Needs iOS 26 and Apple Intelligence.
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return PhoneModel.isReady }
        #endif
        return false
    }

    static func write(_ instructions: String, _ prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return try await PhoneModel.answer(instructions, prompt) }
        #endif
        throw RepositoryError.unavailable("This needs iOS 26 and Apple Intelligence.")
    }

    /// The bubbles in pieces the model can take at once. When there's too much, the oldest goes.
    static func parts(of bubbles: [String], most: Int = mostParts) -> [String] {
        var parts: [String] = []
        var part = ""
        var room = 0
        for bubble in bubbles {
            let line = bubble.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Page numbers and stray marks.
            guard line.filter(\.isLetter).count > 1 else { continue }
            // The model counts a Chinese or Japanese sign for about as much as three or four Latin letters.
            let size = line.unicodeScalars.reduce(1) { $0 + ($1.value < 0x2E80 ? 1 : 4) }
            if size > room {
                if !part.isEmpty { parts.append(part) }
                part = ""
                room = 6000
            }
            part += (part.isEmpty ? "" : "\n") + line.prefix(1500)
            room -= size
        }
        if !part.isEmpty { parts.append(part) }
        return Array(parts.suffix(most))
    }

    /// Nil when the pages have no text to go by.
    static func recap(title: String, bubbles: [String], language: String, write: Writer = StoryRecap.write) async throws -> String? {
        let pieces = parts(of: bubbles)
        guard !pieces.isEmpty else { return nil }
        let instructions = "You remind a reader of what happened in a comic. The text comes from its speech bubbles and may have mistakes and missing names. "
            + "Only tell what the text says, and don't guess what comes next. Answer in \(language), in plain sentences without a heading or a list."
        var notes: [String] = []
        for part in pieces {
            try Task.checkCancellation()
            let before = notes.last.map { "What happened before: \($0)\n\n" } ?? ""
            notes.append(try await write(instructions, "\(before)In three sentences, what happens in this part of \(title)?\n\n\(part)").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard notes.count > 1 else { return notes.first }
        try Task.checkCancellation()
        return try await write(instructions, "In five sentences, sum up these notes on \(title), in the order they happened:\n\n" + notes.joined(separator: "\n"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
private enum PhoneModel {
    /// Made for working on text that is already there, so a fight in a story isn't turned down.
    private static let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)

    static var isReady: Bool { model.isAvailable && model.supportsLocale(Locale.current) }

    static func answer(_ instructions: String, _ prompt: String) async throws -> String {
        do {
            return try await LanguageModelSession(model: model, instructions: instructions).respond(to: prompt).content
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLog.record("The recap failed: \(error)")
            throw RepositoryError.unavailable("Your device's language model couldn't sum up these pages.")
        }
    }
}
#endif

/// The button for a recap, then the recap.
struct StoryRecapView: View {
    let title: String
    /// The order of the speech bubbles.
    var rightToLeft = true
    /// The pages read last, oldest first.
    let pages: () async throws -> [Page]
    var write: StoryRecap.Writer = StoryRecap.write

    private enum Stage: Equatable {
        case idle, reading(Int, Int), writing, done(String), failed(String)
    }

    @State private var stage = Stage.idle
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch stage {
            case .idle:
                Button { start() } label: { Label("Sum up the last chapters", systemImage: "text.quote") }.buttonStyle(.bordered)
            case let .reading(page, count):
                ProgressView(value: Double(page), total: Double(max(count, 1))) {
                    Text(count == 0 ? "Loading the pages" : "Reading page \(min(page + 1, count)) of \(count)").font(.footnote)
                }
            case .writing:
                ProgressView("Writing").frame(maxWidth: .infinity)
            case let .done(text):
                Text("The story so far").font(.headline)
                Text(text).textSelection(.enabled)
                Text("Written on your device from the text on the pages, so it can get things wrong.").font(.caption).foregroundStyle(.secondary)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                Button("Try again") { start() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { task?.cancel() }
    }

    private func start() {
        task?.cancel()
        stage = .reading(0, 0)
        task = Task {
            do {
                let lastRead = try await pages()
                var bubbles: [String] = []
                for (index, page) in lastRead.enumerated() {
                    try Task.checkCancellation()
                    stage = .reading(index, lastRead.count)
                    // One page that doesn't load leaves the rest worth telling.
                    guard let image = try? await ImageLoader.shared.image(for: page.url, headers: page.headers) else { continue }
                    bubbles += (try? await PageTextRecognizer.bubbles(in: image, rightToLeft: rightToLeft))?.map(\.text) ?? []
                }
                try Task.checkCancellation()
                stage = .writing
                let language = Locale(identifier: "en").localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? "English"
                let text = try await StoryRecap.recap(title: title, bubbles: bubbles, language: language, write: write)
                stage = text.map(Stage.done) ?? .failed("There's no text on these pages that your device can read.")
            } catch is CancellationError {
                stage = .idle
            } catch {
                stage = Task.isCancelled ? .idle : .failed(error.userMessage)
            }
        }
    }
}
