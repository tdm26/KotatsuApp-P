import AVFoundation
import NaturalLanguage
import UIKit

/// The text of one speech bubble or caption, and the panel it's in.
struct SpeechBubble: Equatable, Sendable {
    var text: String
    var panel = 0
    /// Where it starts on the page, from 0 to 1.
    var top: CGFloat = 0
    /// Its place on the page, in parts from 0 to 1.
    var box: CGRect = .zero
}

/// Puts the lines found on a page together into bubbles, in the order they're read.
enum SpeechBubbles {
    struct Line: Equatable, Sendable {
        let text: String
        /// Parts of the page from 0 to 1, from the top left.
        let box: CGRect
        /// Written from top to bottom, as in Japanese comics.
        var isColumn = false
    }

    private struct Group {
        var lines: [Line]
        var box: CGRect
    }

    static func make(_ lines: [Line], panels: [CGRect], rightToLeft: Bool) -> [SpeechBubble] {
        let groups = grouped(lines)
        let placed = groups.map { group in (group: group, panel: panel(of: group.box, in: panels)) }
        return panels.indices.flatMap { index in
            ordered(placed.filter { $0.panel == index }.map(\.group), rightToLeft: rightToLeft)
                .map { SpeechBubble(text: joined($0.lines.map(\.text)), panel: index, top: $0.box.minY, box: $0.box) }
        }
    }

    /// A line belongs to the bubble right above it when they share enough of their width.
    private static func grouped(_ lines: [Line]) -> [Group] {
        var groups = columns(lines.filter(\.isColumn))
        for line in lines.filter({ !$0.isColumn }).sorted(by: { $0.box.minY < $1.box.minY }) where !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            let index = groups.firstIndex { group in
                guard let last = group.lines.last?.box, group.lines.last?.isColumn == false else { return false }
                let gap = line.box.minY - last.maxY
                let shared = min(line.box.maxX, group.box.maxX) - max(line.box.minX, group.box.minX)
                let height = min(last.height, line.box.height)
                return gap < height && gap > -height && shared > min(line.box.width, group.box.width) * 0.4
            }
            if let index {
                groups[index].lines.append(line)
                groups[index].box = groups[index].box.union(line.box)
            } else {
                groups.append(Group(lines: [line], box: line.box))
            }
        }
        return groups
    }

    /// Columns are read from right to left: a column belongs to the bubble right beside it when they share enough of their height.
    private static func columns(_ lines: [Line]) -> [Group] {
        var groups: [Group] = []
        for line in lines.sorted(by: { $0.box.maxX > $1.box.maxX }) where !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            let index = groups.firstIndex { group in
                guard let last = group.lines.last?.box else { return false }
                let gap = last.minX - line.box.maxX
                let shared = min(line.box.maxY, group.box.maxY) - max(line.box.minY, group.box.minY)
                let width = min(last.width, line.box.width)
                return gap < width && gap > -width && shared > min(line.box.height, group.box.height) * 0.4
            }
            if let index {
                groups[index].lines.append(line)
                groups[index].box = groups[index].box.union(line.box)
            } else {
                groups.append(Group(lines: [line], box: line.box))
            }
        }
        return groups
    }

    /// Chinese and Japanese have no spaces between words.
    private static func hasNoSpaces(_ character: Character?) -> Bool {
        guard let scalar = character?.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(scalar) || (0x3400...0x9FFF).contains(scalar) || (0xFF00...0xFF9F).contains(scalar)
    }

    /// The panel the middle of a bubble is in, or the nearest one.
    private static func panel(of box: CGRect, in panels: [CGRect]) -> Int {
        let middle = CGPoint(x: box.midX, y: box.midY)
        if let index = panels.firstIndex(where: { $0.contains(middle) }) { return index }
        func distance(_ panel: CGRect) -> CGFloat {
            hypot(max(panel.minX - middle.x, 0, middle.x - panel.maxX), max(panel.minY - middle.y, 0, middle.y - panel.maxY))
        }
        return panels.indices.min { distance(panels[$0]) < distance(panels[$1]) } ?? 0
    }

    /// Top to bottom; bubbles next to each other go in the reading direction.
    private static func ordered(_ groups: [Group], rightToLeft: Bool) -> [Group] {
        var waiting = groups.sorted { $0.box.minY < $1.box.minY }
        var result: [Group] = []
        while let top = waiting.first {
            let isBeside = { (group: Group) -> Bool in
                let shared = min(group.box.maxY, top.box.maxY) - max(group.box.minY, top.box.minY)
                return shared > min(group.box.height, top.box.height) * 0.5
            }
            let row = waiting.filter(isBeside)
            guard !row.isEmpty else { return result + waiting }
            result += row.sorted { rightToLeft ? $0.box.midX > $1.box.midX : $0.box.midX < $1.box.midX }
            waiting.removeAll(where: isBeside)
        }
        return result
    }

    /// "FANTAS-" and "TIC" are one word again.
    static func joined(_ lines: [String]) -> String {
        lines.reduce(into: "") { text, line in
            let line = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                text = line
            } else if text.hasSuffix("-"), text.dropLast().last?.isLetter == true {
                text = String(text.dropLast()) + line
            } else if hasNoSpaces(text.last), hasNoSpaces(line.first) {
                text += line
            } else {
                text += " " + line
            }
        }
    }

    /// Comics are lettered in capitals, which some voices spell out.
    static func spoken(_ text: String) -> String {
        let letters = text.filter(\.isCased)
        guard letters.count > 1, letters.filter(\.isUppercase).count * 10 > letters.count * 7 else { return text }
        return text.lowercased()
    }
}

/// Reads text aloud with the voices on the phone.
@MainActor
final class PageSpeaker: NSObject, ObservableObject {
    static let speedKey = "kotatsu.reader.speech-speed.v1"
    static let speeds: ClosedRange<Double> = 0.7...1.5

    /// Made when it's first needed: it loads the voices, which held up opening every chapter.
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var waiting: CheckedContinuation<Void, Never>?
    /// What's being read, so the end of an older text is never taken for the end of this one.
    private var current: ObjectIdentifier?

    /// Returns when the text has been read, or right away when the task is cancelled.
    func speak(_ text: String) async {
        guard !Task.isCancelled else { return }
        stop()
        let utterance = AVSpeechUtterance(string: SpeechBubbles.spoken(text))
        if let language = NLLanguageRecognizer.dominantLanguage(for: text) {
            utterance.voice = Self.voice(for: language.rawValue)
        }
        let speed = UserDefaults.standard.object(forKey: Self.speedKey) as? Double ?? 1
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(min(max(speed, Self.speeds.lowerBound), Self.speeds.upperBound))
        utterance.postUtteranceDelay = 0.25
        let id = ObjectIdentifier(utterance)
        current = id
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting = continuation
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor in if self.current == id { self.stop() } }
        }
    }

    /// Nil is the phone's own voice, which also has the accent chosen for it.
    private static func voice(for language: String) -> AVSpeechSynthesisVoice? {
        let code = ["zh-Hans": "zh-CN", "zh-Hant": "zh-TW"][language] ?? language
        if AVSpeechSynthesisVoice.currentLanguageCode().hasPrefix(code) { return nil }
        return AVSpeechSynthesisVoice(language: code) ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(code) }
    }

    /// Plays also when the ringer is off, and lowers other sound meanwhile.
    func begin() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    /// `keepsSession`: the volume buttons turn pages, which needs an active session.
    func end(keepsSession: Bool) {
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        if keepsSession { try? session.setActive(true) }
    }

    private func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        current = nil
        waiting?.resume()
        waiting = nil
    }
}

extension PageSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in if self.current == id { self.finish() } }
    }
}
