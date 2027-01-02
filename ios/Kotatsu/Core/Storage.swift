import Foundation

enum AppPaths {
    /// Application Support/Kotatsu — app data that should survive but is not user-visible.
    static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Kotatsu", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Downloaded chapters live in Documents/Downloads so they also show up in the Files app
    /// (Android keeps them in a user-visible folder too).
    static var downloadsDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Downloads", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return url
    }

    /// A file that can't be understood would be written over by the next change. A copy is kept next to it.
    static func keepDamaged(_ file: URL) {
        let copy = file.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: file, to: copy)
    }

    /// After a restart, nothing can be read until the device is unlocked once. iOS may still wake the app for a check.
    static func isLocked(_ folder: URL = dataDirectory) -> Bool {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let file = files.first(where: { $0.pathExtension == "json" }) else { return false }
        return (try? FileHandle(forReadingFrom: file)) == nil
    }

    /// Turns a source id into something safe to use as a folder name.
    static func safeName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let name = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return String(name.prefix(120)).isEmpty ? "item" : String(name.prefix(120))
    }
}

/// Small helper that keeps one Codable value in a JSON file.
struct JSONFileStore<Value: Codable> {
    let url: URL

    init(filename: String, directory: URL = AppPaths.dataDirectory) {
        url = directory.appendingPathComponent(filename)
    }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let value = try? JSONDecoder.kotatsu.decode(Value.self, from: data)
        if value == nil { AppPaths.keepDamaged(url) }
        return value
    }

    func save(_ value: Value) {
        guard let data = try? JSONEncoder.kotatsu.encode(value) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}

extension JSONDecoder {
    static var kotatsu: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

extension JSONEncoder {
    static var kotatsu: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
