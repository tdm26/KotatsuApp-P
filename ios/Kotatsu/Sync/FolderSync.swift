import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Sync between devices through a folder the user picks, for example in iCloud Drive.
/// Apple's CloudKit sync needs a paid developer account, which sideloaded apps don't have,
/// but any app can read and write a folder the user chooses in the Files picker.
/// Each device writes a backup file (the same format as Settings › Backup) and merges the others.
@MainActor
final class FolderSync: ObservableObject {
    static let shared = FolderSync()

    @Published private(set) var folderName: String?
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isSyncing = false

    private let defaults: UserDefaults
    private let removalsFile: JSONFileStore<SyncRemovals>
    /// What this device wrote last, to leave the files alone when nothing changed. Other devices would read them all again.
    private var written: [String: Data] = [:]
    private var running: Task<Void, Never>?
    private var removals = SyncRemovals()
    private enum Keys {
        static let bookmark = "kotatsu.sync.folder-bookmark"
        static let lastSync = "kotatsu.sync.last"
        static let seen = "kotatsu.sync.seen-dates"
        static let device = "kotatsu.sync.device-id"
        static let settings = "kotatsu.sync.include-settings"
    }

    /// Also sync settings (reader, look, sites turned on). On by default.
    @Published var includeSettings: Bool {
        didSet { defaults.set(includeSettings, forKey: Keys.settings) }
    }

    /// True while the app is on screen; the app syncs every few minutes then.
    var appIsActive = false
    static let autoSyncMinutes: UInt64 = 5

    /// One file per device, so two phones never write the same file at once.
    var deviceFileName: String { "Kotatsu sync - \(deviceID).bk.zip" }
    var settingsFileName: String { SettingsSync.filePrefix + deviceID + ".plist" }
    static let filePrefix = "Kotatsu sync - "

    var deviceID: String {
        if let id = defaults.string(forKey: Keys.device) { return id }
        let id = String(UUID().uuidString.prefix(8))
        defaults.set(id, forKey: Keys.device)
        return id
    }

    init(defaults: UserDefaults = .standard, dataDirectory: URL? = nil) {
        self.defaults = defaults
        removalsFile = JSONFileStore(filename: "sync-removals.json", directory: dataDirectory ?? AppPaths.dataDirectory)
        let value = defaults.double(forKey: Keys.lastSync)
        lastSync = value > 0 ? Date(timeIntervalSince1970: value) : nil
        includeSettings = defaults.object(forKey: Keys.settings) as? Bool ?? true
        folderName = resolveFolder()?.lastPathComponent
    }

    var isEnabled: Bool { folderName != nil }

    // MARK: Folder

    func setFolder(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(bookmark, forKey: Keys.bookmark)
            folderName = url.lastPathComponent
            lastError = nil
        } catch {
            lastError = "Could not keep access to that folder: \(error.localizedDescription)"
        }
    }

    func stop() {
        defaults.removeObject(forKey: Keys.bookmark)
        defaults.removeObject(forKey: Keys.seen)
        // What's removed while sync is off says nothing about the other devices.
        removalsFile.save(SyncRemovals())
        folderName = nil
    }

    private func resolveFolder() -> URL? {
        guard let data = defaults.data(forKey: Keys.bookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: Keys.bookmark)
        }
        return url
    }

    // MARK: Sync

    /// Merges what other devices wrote, then writes this device's file. When a sync is already going, another one
    /// follows it: that one may have missed what was read since.
    func sync(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore, registry: SourceRegistry) async {
        while let running { await running.value }
        guard isEnabled else { return }
        let task = Task { await syncOnce(library: library, progress: progress, bookmarks: bookmarks, registry: registry) }
        running = task
        await task.value
    }

    /// Reading and writing files can take long, for example while iCloud fetches one, so that happens away from the
    /// main thread. Everything in between happens at once, so nothing can be removed or read halfway.
    private func syncOnce(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore, registry: SourceRegistry) async {
        defer { running = nil }
        guard let folder = resolveFolder() else { return }
        isSyncing = true
        defer { isSyncing = false }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        do {
            var seen = defaults.dictionary(forKey: Keys.seen) as? [String: Double] ?? [:]
            let seenBefore = seen, mine = deviceFileName, mySettings = includeSettings ? settingsFileName : nil
            let others = try await Task.detached(priority: .utility) {
                try Self.readOthers(in: folder, seen: seenBefore, mine: mine, mySettings: mySettings)
            }.value
            // Turned off in the meantime.
            guard isEnabled else { return }

            removals = removalsFile.load() ?? SyncRemovals()
            removals.update(current: SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks))
            for other in others.devices {
                _ = BackupManager.shared.merge(other.state, library: library, progress: progress, bookmarks: bookmarks, registry: registry) { state in
                    self.removals.merge(removed: state.removed ?? [:], revived: state.revived ?? [:])
                    self.removals.rename(library, like: state.categories)
                    self.removals.filter(&state)
                }
                seen[other.name] = other.modified
            }
            defaults.set(seen, forKey: Keys.seen)
            removals.apply(library: library, progress: progress, bookmarks: bookmarks)
            removals.finish(current: SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks))
            removalsFile.save(removals)
            let state = BackupManager.snapshot(library: library, progress: progress, bookmarks: bookmarks, registry: registry, removals: removals)
            // A new device waits until it could read the settings of the others.
            let isTooEarly = others.missedSettings && others.settings == nil && SettingsSync.isJoining(defaults)
            let settings = mySettings == nil || isTooEarly ? nil : syncedSettings(newest: others.settings, registry: registry)

            let file = folder.appendingPathComponent(mine), before = written[file.path]
            written[file.path] = try await Task.detached(priority: .utility) {
                try Self.write(state, to: file, unless: before)
            }.value
            if let mySettings, let settings {
                let file = folder.appendingPathComponent(mySettings), before = written[file.path]
                written[file.path] = try await Task.detached(priority: .utility) {
                    try Self.write(settings, id: settings, to: file, unless: before)
                }.value
            }
            lastSync = Date()
            defaults.set(lastSync?.timeIntervalSince1970, forKey: Keys.lastSync)
            lastError = nil
        } catch {
            lastError = error.userMessage
            AppLog.record("Sync failed: \(error.userMessage)")
        }
    }

    /// Takes the newest settings any device wrote, and returns this device's file.
    private func syncedSettings(newest: (values: [String: Any], changedAt: Date)?, registry: SourceRegistry) -> Data? {
        let isJoining = SettingsSync.isJoining(defaults)
        var changedAt = SettingsSync.localChangeDate(defaults)
        if let newest, isJoining || newest.changedAt > changedAt {
            SettingsSync.apply(newest.values, to: defaults, changedAt: newest.changedAt)
            changedAt = newest.changedAt
            ReaderSettingsStore.shared.reload()
            ContentSettingsStore.shared.reload()
            registry.reloadEnabledFromDefaults()
            AppLog.record("Sync: took settings from another device")
        }
        return SettingsSync.encode(values: SettingsSync.snapshot(defaults), changedAt: changedAt)
    }

    private struct Others: @unchecked Sendable {
        var devices: [(name: String, modified: Double, state: IOSBackupState)] = []
        var settings: (values: [String: Any], changedAt: Date)?
        /// Another device's settings are there, but can't be read yet, for example without a connection.
        var missedSettings = false
    }

    /// The other devices' files that changed since `seen`, and the newest settings.
    nonisolated private static func readOthers(in folder: URL, seen: [String: Double], mine: String, mySettings: String?) throws -> Others {
        var others = Others()
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]).map(realFile) {
            let name = file.lastPathComponent
            if isOtherDeviceFile(name, mine: mine) {
                // iCloud Drive may only have a placeholder for files from other devices.
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
                guard modified > (seen[name] ?? 0), let data = coordinatedRead(file), let zip = try? ZipReader(data: data),
                      let state = BackupManager.state(in: zip) else { continue }
                others.devices.append((name, modified, state))
            } else if let mySettings, name.hasPrefix(SettingsSync.filePrefix), name != mySettings {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                guard let data = coordinatedRead(file), let decoded = SettingsSync.decode(data) else {
                    others.missedSettings = true
                    continue
                }
                if decoded.changedAt > others.settings?.changedAt ?? .distantPast { others.settings = decoded }
            }
        }
        return others
    }

    nonisolated private static func write(_ state: IOSBackupState, to file: URL, unless before: Data?) throws -> Data {
        let id = try JSONEncoder.kotatsu.encode(state)
        return try write(try BackupManager.file(of: state), id: id, to: file, unless: before)
    }

    /// Returns a code for `id`, what the file says. When that's `before` and the file is still there, it's left alone.
    nonisolated private static func write(_ data: @autoclosure () throws -> Data, id: Data, to file: URL, unless before: Data?) throws -> Data {
        let code = Data(SHA256.hash(data: id))
        if code != before || !FileManager.default.fileExists(atPath: file.path) { try coordinatedWrite(try data(), to: file) }
        return code
    }

    /// iCloud Drive can show a file that isn't on this device yet as ".Name.icloud".
    nonisolated static func realFile(_ file: URL) -> URL {
        let name = file.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return file }
        return file.deletingLastPathComponent().appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
    }

    nonisolated static func isOtherDeviceFile(_ name: String, mine: String) -> Bool {
        name.hasPrefix(filePrefix) && name.hasSuffix(".bk.zip") && name != mine
    }

    nonisolated private static func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        return result
    }

    nonisolated private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { writeURL in
            do { try data.write(to: writeURL, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinatorError ?? writeError { throw error }
    }
}

/// Settings > Sync.
struct FolderSyncSection: View {
    @ObservedObject private var sync = FolderSync.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var bookmarks: BookmarksStore
    @EnvironmentObject private var registry: SourceRegistry
    @State private var showPicker = false

    var body: some View {
        Section {
            if let name = sync.folderName {
                LabeledContent("Sync folder", value: name)
                if let last = sync.lastSync {
                    LabeledContent("Last sync", value: last.formatted(.relative(presentation: .named)))
                }
                Button {
                    Task { await sync.sync(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry) }
                } label: {
                    HStack {
                        Text("Sync now")
                        if sync.isSyncing { Spacer(); ProgressView() }
                    }
                }
                .disabled(sync.isSyncing)
                Toggle("Sync settings too", isOn: $sync.includeSettings)
                Button("Stop syncing", role: .destructive) { sync.stop() }
            } else {
                Button("Choose a sync folder") { showPicker = true }
            }
        } header: {
            Text("Sync between devices")
        } footer: {
            if let error = sync.lastError {
                Text(error)
            } else {
                Text("Pick the same folder in iCloud Drive (or another cloud drive in Files) on each iPhone or iPad. Your library, reading progress, bookmarks, statistics, sites and settings sync when the app opens and closes, and every few minutes while it's open. Works on Mac too. What you remove from your library, history or bookmarks goes away on your other devices too.")
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result {
                sync.setFolder(url)
                Task { await sync.sync(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry) }
            }
        }
    }
}
