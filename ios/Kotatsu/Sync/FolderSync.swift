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
    private let removalsFile = JSONFileStore<SyncRemovals>(filename: "sync-removals.json")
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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

    /// Merges what other devices wrote, then writes this device's file.
    func sync(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore, registry: SourceRegistry) async {
        guard !isSyncing, let folder = resolveFolder() else { return }
        isSyncing = true
        defer { isSyncing = false }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        do {
            removals = removalsFile.load() ?? SyncRemovals()
            removals.update(current: SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks))
            try await mergeOthers(in: folder, library: library, progress: progress, bookmarks: bookmarks, registry: registry)
            removals.apply(library: library, progress: progress, bookmarks: bookmarks)
            removals.finish(current: SyncRemovals.current(library: library, progress: progress, bookmarks: bookmarks))
            removalsFile.save(removals)
            let data = try BackupManager.makeBackup(library: library, progress: progress, bookmarks: bookmarks, registry: registry, removals: removals)
            try coordinatedWrite(data, to: folder.appendingPathComponent(deviceFileName))
            if includeSettings {
                try syncSettings(in: folder, registry: registry)
            }
            lastSync = Date()
            defaults.set(lastSync?.timeIntervalSince1970, forKey: Keys.lastSync)
            lastError = nil
        } catch {
            lastError = error.userMessage
            AppLog.record("Sync failed: \(error.userMessage)")
        }
    }

    /// Takes the newest settings any device wrote, then writes this device's settings.
    private func syncSettings(in folder: URL, registry: SourceRegistry) throws {
        let localDate = SettingsSync.localChangeDate(defaults)
        var newest: (values: [String: Any], changedAt: Date)?
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in files {
            let name = file.lastPathComponent
            guard name.hasPrefix(SettingsSync.filePrefix), name != settingsFileName else { continue }
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            guard let data = coordinatedRead(file), let decoded = SettingsSync.decode(data) else { continue }
            let best = newest?.changedAt ?? localDate
            if decoded.changedAt > best { newest = decoded }
        }
        var changedAt = localDate
        if let newest {
            SettingsSync.apply(newest.values, to: defaults, changedAt: newest.changedAt)
            changedAt = newest.changedAt
            ReaderSettingsStore.shared.reload()
            ContentSettingsStore.shared.reload()
            registry.reloadEnabledFromDefaults()
            AppLog.record("Sync: took settings from another device")
        }
        let values = SettingsSync.snapshot(defaults)
        if let data = SettingsSync.encode(values: values, changedAt: changedAt) {
            try coordinatedWrite(data, to: folder.appendingPathComponent(settingsFileName))
        }
    }

    private func mergeOthers(in folder: URL, library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore, registry: SourceRegistry) async throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        var seen = defaults.dictionary(forKey: Keys.seen) as? [String: Double] ?? [:]
        for file in files where Self.isOtherDeviceFile(file.lastPathComponent, mine: deviceFileName) {
            // iCloud Drive may only have a placeholder for files from other devices.
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            guard modified > (seen[file.lastPathComponent] ?? 0) else { continue }
            guard let data = coordinatedRead(file), let zip = try? ZipReader(data: data) else { continue }
            _ = try await BackupManager.shared.restore(zip: zip, library: library, progress: progress, bookmarks: bookmarks, registry: registry) { state in
                self.removals.merge(removed: state.removed ?? [:], revived: state.revived ?? [:])
                self.removals.rename(library, like: state.categories)
                self.removals.filter(&state)
            }
            seen[file.lastPathComponent] = modified
        }
        defaults.set(seen, forKey: Keys.seen)
    }

    nonisolated static func isOtherDeviceFile(_ name: String, mine: String) -> Bool {
        name.hasPrefix(filePrefix) && name.hasSuffix(".bk.zip") && name != mine
    }

    private func coordinatedRead(_ url: URL) -> Data? {
        var result: Data?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        return result
    }

    private func coordinatedWrite(_ data: Data, to url: URL) throws {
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
