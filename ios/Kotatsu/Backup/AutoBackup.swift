import SwiftUI

/// Makes a backup once a day when the app is opened and keeps the last few, so something removed by mistake
/// can be brought back. The files are in Documents/Backups, which also shows in the Files app.
@MainActor
final class AutoBackup: ObservableObject {
    static let shared = AutoBackup()

    struct File: Identifiable, Equatable {
        let url: URL
        let date: Date
        let bytes: Int
        var id: URL { url }
    }

    nonisolated static let keptFiles = 7
    nonisolated static let prefix = "kotatsu_auto_"

    @Published var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.isOnKey) } }
    @Published private(set) var files: [File] = []

    private static let isOnKey = "kotatsu.auto-backup.on"
    private let defaults: UserDefaults
    private let folder: URL
    private var isBackingUp = false

    init(defaults: UserDefaults = .standard, folder: URL? = nil) {
        self.defaults = defaults
        self.folder = folder ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups", isDirectory: true)
        isOn = defaults.object(forKey: Self.isOnKey) as? Bool ?? true
        reload()
    }

    func reload() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        files = urls.filter { $0.lastPathComponent.hasPrefix(Self.prefix) }
            .compactMap { url in
                guard let values = try? url.resourceValues(forKeys: keys), let date = values.contentModificationDate else { return nil }
                return File(url: url, date: date, bytes: values.fileSize ?? 0)
            }
            .sorted { $0.date > $1.date }
    }

    /// Whether today still needs a backup.
    func isDue(now: Date = Date()) -> Bool {
        reload()
        guard isOn else { return false }
        guard let last = files.first?.date else { return true }
        return !Calendar.current.isDate(last, inSameDayAs: now)
    }

    /// Notes what's here before it returns; the file is made after that, away from the main thread.
    @discardableResult
    func backUpIfDue(library: LibraryStore, progress: ReadingProgressStore, bookmarks: BookmarksStore, registry: SourceRegistry) -> Task<Void, Never>? {
        // An empty app has nothing to save, and must not push out the backups that do.
        guard !isBackingUp, !library.entries.isEmpty || !progress.entries.isEmpty, isDue() else { return nil }
        isBackingUp = true
        let state = BackupManager.snapshot(library: library, progress: progress, bookmarks: bookmarks, registry: registry)
        return Task {
            defer { isBackingUp = false }
            do {
                try save(await Task.detached(priority: .utility) { try BackupManager.file(of: state) }.value)
            } catch {
                AppLog.record("Automatic backup failed: \(error.userMessage)")
            }
        }
    }

    /// Writes a new file and removes the oldest ones over the limit.
    func save(_ data: Data, now: Date = Date()) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = BackupManager.fileName(date: now).replacingOccurrences(of: "kotatsu_", with: Self.prefix)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        reload()
        for file in files.dropFirst(Self.keptFiles) { try? FileManager.default.removeItem(at: file.url) }
        reload()
    }

    func delete(_ file: File) {
        try? FileManager.default.removeItem(at: file.url)
        reload()
    }
}

/// Settings > Sync and backup > Automatic backups.
struct AutoBackupsView: View {
    @ObservedObject private var backups = AutoBackup.shared
    @ObservedObject private var manager = BackupManager.shared
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var bookmarks: BookmarksStore
    @EnvironmentObject private var registry: SourceRegistry
    @State private var chosen: AutoBackup.File?
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Toggle("Back up every day", isOn: $backups.isOn)
            } footer: {
                Text("Made when you open the app. The last \(AutoBackup.keptFiles) are kept in Files › On My iPhone › Kotatsu › Backups. Deleting the app deletes them too, so share one to a safe place now and then, or turn on sync.")
            }
            Section("Saved backups") {
                if backups.files.isEmpty {
                    Text("None yet").foregroundStyle(.secondary)
                }
                ForEach(backups.files) { file in
                    HStack {
                        Button {
                            chosen = file
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.date.formatted(date: .complete, time: .shortened)).foregroundStyle(Color.primary)
                                Text(file.bytes.byteString).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(manager.isWorking)
                        .accessibilityHint("Restores this backup")
                        ShareLink(item: file.url) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Share this backup")
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { backups.delete(file) }
                    }
                }
            }
        }
        .navigationTitle("Automatic backups")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { backups.reload() }
        .confirmationDialog(
            "Restore this backup?",
            isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
            titleVisibility: .visible, presenting: chosen
        ) { file in
            Button("Restore") { restore(file) }
        } message: { _ in
            Text("Titles, history and bookmarks from it are added back. Nothing you have now is removed.")
        }
        .alert("Backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func restore(_ file: AutoBackup.File) {
        Task {
            do {
                message = try await manager.restoreFile(from: file.url, library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
            } catch {
                message = error.userMessage
            }
        }
    }
}
