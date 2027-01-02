import Foundation
import PDFKit

/// Which way a comic file says it's read. Remembered by title, because the file isn't opened again to go on reading.
enum ComicDirection {
    static let key = "kotatsu.local.right-to-left.v1"

    /// True for right to left, false for left to right, nil when the file doesn't say.
    static func isRightToLeft(_ mangaKey: String, defaults: UserDefaults = .standard) -> Bool? {
        (defaults.dictionary(forKey: key) as? [String: Bool])?[mangaKey]
    }

    static func note(_ isRightToLeft: Bool?, for mangaKey: String, defaults: UserDefaults = .standard) {
        var known = defaults.dictionary(forKey: key) as? [String: Bool] ?? [:]
        guard known[mangaKey] != isRightToLeft else { return }
        known[mangaKey] = isRightToLeft
        defaults.set(known, forKey: key)
    }

    /// The "Manga" field of a ComicInfo.xml. "Yes" alone only says what kind of comic it is.
    static func inComicInfo(_ value: String?) -> Bool? {
        switch value?.lowercased() {
        case "yesandrighttoleft": return true
        case "no": return false
        default: return nil
        }
    }

    /// Many programs write "left to right" into every PDF and EPUB, so only the other way says something.
    static func inPDF(_ document: PDFDocument) -> Bool? {
        guard let catalog = document.documentRef?.catalog else { return nil }
        var preferences: CGPDFDictionaryRef?
        var name: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetDictionary(catalog, "ViewerPreferences", &preferences), let preferences,
              CGPDFDictionaryGetName(preferences, "Direction", &name), let name else { return nil }
        return String(cString: name) == "R2L" ? true : nil
    }
}
