import Foundation

/// Syncs app settings (reader, look, sites turned on, ...) through the sync folder.
/// Each device writes its own settings file; the most recently changed settings win.
enum SettingsSync {
    static let filePrefix = "Kotatsu settings - "

    /// Settings that make sense on every device. Things tied to one device (the sync folder,
    /// app lock, download limits, notification timing) stay out.
    static let syncedPrefixes = [
        "kotatsu.reader.", "kotatsu.theme.", "kotatsu.explore.", "kotatsu.sources.",
        "kotatsu.library.sort", "kotatsu.library.show-", "kotatsu.library.saved-views", "kotatsu.feed.", "kotatsu.content-filter", "kotatsu.mangadex."
    ]

    private static let hashKey = "kotatsu.sync.settings-hash"
    private static let changedKey = "kotatsu.sync.settings-changed"

    static func isSynced(_ key: String) -> Bool {
        syncedPrefixes.contains { key.hasPrefix($0) }
    }

    static func snapshot(_ defaults: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where isSynced(key) {
            values[key] = value
        }
        return values
    }

    /// A stable summary of the values, to notice when settings change. Keys are sorted
    /// because dictionary order isn't fixed.
    static func fingerprint(_ values: [String: Any]) -> Data {
        var out = Data()
        for key in values.keys.sorted() {
            out.append(Data(key.utf8))
            guard let value = values[key] else { continue }
            if let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) {
                out.append(data)
            }
        }
        return out
    }

    /// True until this device's settings were synced once. What's set on a new device are mostly the app's own defaults,
    /// which must not replace the settings of the others.
    static func isJoining(_ defaults: UserDefaults) -> Bool { defaults.data(forKey: hashKey) == nil }

    /// When this device's settings last changed. Updated whenever the snapshot differs from the last one seen.
    static func localChangeDate(_ defaults: UserDefaults, now: Date = Date()) -> Date {
        let print = fingerprint(snapshot(defaults))
        if defaults.data(forKey: hashKey) != print {
            defaults.set(print, forKey: hashKey)
            defaults.set(now.timeIntervalSince1970, forKey: changedKey)
            return now
        }
        let saved = defaults.double(forKey: changedKey)
        return saved > 0 ? Date(timeIntervalSince1970: saved) : now
    }

    static func encode(values: [String: Any], changedAt: Date) -> Data? {
        let file: [String: Any] = ["changedAt": changedAt, "values": values]
        return try? PropertyListSerialization.data(fromPropertyList: file as NSDictionary, format: .xml, options: 0)
    }

    static func decode(_ data: Data) -> (values: [String: Any], changedAt: Date)? {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let file = object as? [String: Any],
              let changedAt = file["changedAt"] as? Date,
              let values = file["values"] as? [String: Any] else { return nil }
        return (values, changedAt)
    }

    /// Writes the other device's settings over these ones. Only synced keys are touched.
    static func apply(_ values: [String: Any], to defaults: UserDefaults, changedAt: Date) {
        for key in snapshot(defaults).keys where values[key] == nil {
            defaults.removeObject(forKey: key)
        }
        for (key, value) in values where isSynced(key) {
            defaults.set(value, forKey: key)
        }
        defaults.set(fingerprint(snapshot(defaults)), forKey: hashKey)
        defaults.set(changedAt.timeIntervalSince1970, forKey: changedKey)
    }
}
