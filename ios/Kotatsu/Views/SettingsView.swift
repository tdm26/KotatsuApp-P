import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @EnvironmentObject private var readerSettings: ReaderSettingsStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var downloads: DownloadManager
    @AppStorage(MangaDexRepository.languageKey) private var mangaDexLanguage = "en"
    @AppStorage(MangaDexRepository.dataSaverKey) private var mangaDexDataSaver = false
    @State private var cacheSize = 0
    @AppStorage(Onboarding.doneKey) private var onboardingDone = true

    private let languages: [(String, String)] = [
        ("en", "English"), ("es", "Spanish"), ("es-la", "Spanish (Latin America)"), ("pt-br", "Portuguese (Brazil)"),
        ("fr", "French"), ("de", "German"), ("it", "Italian"), ("ru", "Russian"), ("id", "Indonesian"),
        ("vi", "Vietnamese"), ("tr", "Turkish"), ("pl", "Polish"), ("ja", "Japanese"), ("ko", "Korean"),
        ("zh", "Chinese (Simplified)"), ("zh-hk", "Chinese (Traditional)")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Show", selection: $contentSettings.mode) {
                        ForEach(ContentFilterMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } header: {
                    Text("Content")
                } footer: {
                    Text(contentSettings.mode.detail)
                }

                AppearanceSection()

                Section("Reader") {
                    Picker("Default mode", selection: $readerSettings.defaultMode) {
                        ForEach(ReaderMode.allCases) { Text($0.title).tag($0) }
                    }
                    if readerSettings.defaultMode.isPaged {
                        Toggle("Open webtoons as a long strip", isOn: $readerSettings.stripForWebtoons)
                    }
                    Toggle("Tap sides to turn pages", isOn: $readerSettings.tapToTurn)
                    Toggle("Keep screen on while reading", isOn: $readerSettings.keepScreenOn)
                    Toggle("Gaps between webtoon pages", isOn: $readerSettings.webtoonGaps)
                    Picker("Background", selection: $readerSettings.background) {
                        ForEach(ReaderBackground.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section {
                    NavigationLink {
                        SourcesSettingsView()
                    } label: {
                        LabeledContent("Sources", value: "\(registry.enabledIDs.count) on of \(registry.repositories.count)")
                    }
                } footer: {
                    Text("Turn on the sites you read. Sites marked \"ported from Android\" use the same site engines as the Android app.")
                }

                Section("MangaDex") {
                    Picker("Chapter language", selection: $mangaDexLanguage) {
                        ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    Toggle("Data saver (smaller images)", isOn: $mangaDexDataSaver)
                }

                Section {
                    Toggle("Incognito mode", isOn: $progressStore.incognito)
                } header: {
                    Text("History")
                } footer: {
                    Text("While incognito mode is on, reading progress is not saved.")
                }

                ChapterAlertsSection()

                AppLockSection()

                TrackingSection()

                FolderSyncSection()

                BackupSection()

                SmartDownloadsSection()

                Section("Storage") {
                    LabeledContent("Downloaded chapters", value: downloads.totalBytes.byteString)
                    LabeledContent("Image cache", value: cacheSize.byteString)
                    Button("Clear image cache") {
                        Task {
                            await ImageLoader.shared.clearCache()
                            await DetailsCache.shared.clear()
                            cacheSize = await ImageLoader.shared.diskUsage()
                        }
                    }
                }

                Section {
                    NavigationLink {
                        CrashReportsView()
                    } label: {
                        Label("Crash reports", systemImage: "ladybug")
                    }
                } header: {
                    Text("Help")
                } footer: {
                    Text("If the app crashes or freezes, a report is saved here so you can send it.")
                }

                AppUpdatesSection()

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.versionString)
                    Button("Show the welcome tour again") { onboardingDone = false }
                    Text("Kotatsu for iPhone is a port of the Kotatsu Android app, distributed under the GPLv3 license.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .task { cacheSize = await ImageLoader.shared.diskUsage() }
        }
    }
}

extension Bundle {
    var versionString: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

/// Settings > Backup and restore, compatible with the Android app's backup files.
struct BackupSection: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @EnvironmentObject private var bookmarks: BookmarksStore
    @EnvironmentObject private var registry: SourceRegistry
    @StateObject private var manager = BackupManager.shared
    @State private var exportDocument: BackupDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var resultMessage: String?

    var body: some View {
        Section {
            Button("Create backup") {
                do {
                    let data = try BackupManager.makeBackup(library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
                    exportDocument = BackupDocument(data: data)
                    showExporter = true
                } catch {
                    resultMessage = error.userMessage
                }
            }
            .disabled(manager.isWorking)
            Button("Restore from backup") { showImporter = true }
                .disabled(manager.isWorking)
            if manager.isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(manager.status ?? "Restoring…").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Backup and restore")
        } footer: {
            Text("Backups use the Android app's format, so you can restore a backup from Kotatsu on Android here, and restore an iPhone backup on Android. You can also restore a Tachiyomi or Mihon backup (.tachibk): titles from sites this app has come across with their categories and read chapters. Restoring adds to what you already have.")
        }
        .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .zip, defaultFilename: BackupManager.fileName()) { result in
            if case let .failure(error) = result { resultMessage = error.userMessage }
            else { resultMessage = "Backup saved." }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .data]) { result in
            switch result {
            case let .success(url):
                Task {
                    do {
                        resultMessage = try await manager.restoreFile(from: url, library: library, progress: progressStore, bookmarks: bookmarks, registry: registry)
                    } catch {
                        resultMessage = error.userMessage
                    }
                }
            case let .failure(error):
                resultMessage = error.userMessage
            }
        }
        .alert("Backup", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(resultMessage ?? "")
        }
    }
}

/// Settings > New chapter alerts.
struct ChapterAlertsSection: View {
    @EnvironmentObject private var alerts: ChapterAlerts
    @AppStorage(LibraryStore.skipFinishedKey) private var skipFinished = false

    var body: some View {
        Section {
            Toggle("New chapter alerts", isOn: $alerts.isEnabled)
            if alerts.isEnabled {
                Picker("Check every", selection: $alerts.intervalHours) {
                    ForEach(ChapterAlerts.intervals, id: \.self) { hours in
                        Text(hours == 1 ? "1 hour" : "\(hours) hours").tag(hours)
                    }
                }
                if let last = alerts.lastRun {
                    LabeledContent("Last check", value: last.formatted(.relative(presentation: .named)))
                }
            }
            Toggle("Skip finished series when checking", isOn: $skipFinished)
        } header: {
            Text("Notifications")
        } footer: {
            if alerts.permissionDenied {
                Text("Notifications are off for Kotatsu. Turn them on in the iPhone Settings app under Notifications.")
            } else {
                Text("Checks the titles in your library for new chapters in the background and notifies you. iOS decides the exact time, and checks also run when you open the app.")
            }
        }
    }
}

/// Settings > Downloads.
struct SmartDownloadsSection: View {
    @ObservedObject private var smart = SmartDownloads.shared

    var body: some View {
        Section {
            Toggle("Download new chapters", isOn: $smart.autoDownloadNew)
            Picker("Save ahead while reading", selection: $smart.downloadAhead) {
                ForEach(SmartDownloads.aheadChoices, id: \.self) { count in
                    Text(count == 0 ? "Off" : count == 1 ? "Next chapter" : "Next \(count) chapters").tag(count)
                }
            }
            if smart.autoDownloadNew || smart.downloadAhead > 0 {
                Toggle("Only on Wi-Fi", isOn: $smart.wifiOnly)
            }
            if smart.autoDownloadNew {
                Toggle("Only while charging", isOn: $smart.chargingOnly)
            }
            Toggle("Delete chapters after reading", isOn: $smart.deleteAfterReading)
            Picker("Storage limit", selection: $smart.storageLimitMB) {
                ForEach(SmartDownloads.storageLimits, id: \.self) { mb in
                    Text(mb == 0 ? "No limit" : (mb * 1_000_000).byteString).tag(mb)
                }
            }
        } header: {
            Text("Downloads")
        } footer: {
            Text("New chapters found by the library update check are downloaded automatically; if you're not on Wi-Fi or charging, they wait until you are. Saving ahead downloads the next unread chapters when you open a chapter of a title in your library. Downloads stop at the storage limit. A downloaded chapter you read to the end is removed when you move on to the next one or close the reader.")
        }
    }
}
