import SwiftUI
import UniformTypeIdentifiers

/// The pages of Settings. Each lists what's on it, so a setting can be found by name.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case appearance, reader, sites, updates, downloads, privacy, tracking, sync, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "Appearance"
        case .reader: return "Reader"
        case .sites: return "Sites and content"
        case .updates: return "New chapters"
        case .downloads: return "Downloads and storage"
        case .privacy: return "Privacy"
        case .tracking: return "Tracking"
        case .sync: return "Sync and backup"
        case .about: return "Updates, help and about"
        }
    }

    var summary: String {
        switch self {
        case .appearance: return "Theme, colour and app icon"
        case .reader: return "Reading mode, page turns and background"
        case .sites: return "Your sites, adult titles and MangaDex"
        case .updates: return "Alerts and how often to check"
        case .downloads: return "Automatic downloads and space used"
        case .privacy: return "App lock and incognito mode"
        case .tracking: return "AniList, MyAnimeList, Kitsu and MangaUpdates"
        case .sync: return "Other devices and backup files"
        case .about: return "App updates, crash reports and the tour"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: return "paintpalette"
        case .reader: return "book"
        case .sites: return "globe"
        case .updates: return "bell"
        case .downloads: return "arrow.down.circle"
        case .privacy: return "lock"
        case .tracking: return "checklist"
        case .sync: return "arrow.triangle.2.circlepath"
        case .about: return "info.circle"
        }
    }

    /// The names of the settings on the page, as shown there.
    var settings: [String] {
        switch self {
        case .appearance: return ["Theme", "Dark mode", "Pure black (AMOLED)", "Colour", "Cover colours on title pages", "App icon", "Open the app on", "Tabs"]
        case .reader: return ["Default mode", "Open webtoons as a long strip", "Panel by panel"]
        case .sites: return ["Sites", "Find and add sites", "Kids friendly", "Adult titles (18+)", "Hidden titles", "MangaDex chapter language", "Data saver (smaller images)", "Smaller pictures", "Private DNS"]
        case .updates: return ["New chapter alerts", "Notifications", "Check every", "Skip finished series when checking", "Check titles when a chapter is expected"]
        case .downloads: return ["Download new chapters", "Save ahead while reading", "Only on Wi-Fi", "Only while charging", "Delete chapters after reading", "Storage limit", "Clear image cache", "Clear cookies"]
        case .privacy: return ["Incognito mode", "App lock", "Face ID and passcode", "Lock after", "Show my library in iPhone search"]
        case .tracking: return ["AniList", "MyAnimeList", "Kitsu", "MangaUpdates", "Reading lists", "Link library titles", "Add titles from my list", "Offer tracking for new titles", "Send my stars as scores"]
        case .sync: return ["Sync between devices", "iCloud Drive", "Sync settings too", "Backup and restore", "Automatic backups", "Add titles from a list", "Share my library as a spreadsheet", "Restore from Android, Tachiyomi or Mihon"]
        case .about: return ["Tell me about new versions", "What's new", "AltStore and SideStore", "Crash reports", "Version", "Show the welcome tour again"]
        }
    }

    struct Match: Identifiable, Hashable {
        let page: SettingsPage
        let name: String
        /// Where it is on the Reader page.
        var part: ReaderPart?
        var id: String { page.rawValue + name }
    }

    /// Settings that hold every word of the search text in their name or their page's title.
    static func search(_ text: String) -> [Match] {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        return allCases.flatMap { page in
            let all = page.settings.map { Match(page: page, name: $0) }
                + (page == .reader ? ReaderPart.allCases.flatMap { part in part.settings.map { Match(page: page, name: $0, part: part) } } : [])
            return all.filter { match in
                let text = [match.name, page.title, match.part?.title ?? ""].joined(separator: " ")
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @ObservedObject private var updates = AppUpdates.shared
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Toggle(isOn: $progressStore.incognito) {
                            Label("Incognito mode", systemImage: "eyeglasses")
                        }
                    } footer: {
                        Text("While it's on, what you read isn't saved.")
                    }
                    Section {
                        ForEach(SettingsPage.allCases) { page in
                            NavigationLink(value: page) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(page.title)
                                        Text(page == .about && updates.newer != nil ? "A new version is ready" : page.summary)
                                            .font(.footnote)
                                            .foregroundStyle(page == .about && updates.newer != nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    }
                                } icon: {
                                    Image(systemName: page.systemImage)
                                }
                            }
                        }
                    }
                } else {
                    let matches = SettingsPage.search(query)
                    if matches.isEmpty {
                        Text("No setting has that name.").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { match in
                        NavigationLink(value: match) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.name)
                                Text([match.page.title, match.part?.title].compactMap { $0 }.joined(separator: " › ")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsPage.self) { SettingsPageView(page: $0) }
            .navigationDestination(for: SettingsPage.Match.self) { match in
                if let part = match.part { ReaderPartPage(part: part) } else { SettingsPageView(page: match.page) }
            }
            .searchable(text: $query, prompt: "Find a setting")
        }
    }
}

struct SettingsPageView: View {
    let page: SettingsPage
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @AppStorage(Onboarding.doneKey) private var onboardingDone = true
    @AppStorage(PhoneSearch.isOnKey) private var phoneSearch = true

    var body: some View {
        Form {
            switch page {
            case .appearance: AppearanceSection()
            case .reader: ReaderDefaultsSection()
            case .sites: SitesAndContentSections()
            case .updates: ChapterAlertsSection()
            case .downloads:
                SmartDownloadsSection()
                StorageSection()
            case .privacy:
                AppLockSection()
                Section {
                    Toggle("Incognito mode", isOn: $progressStore.incognito)
                } header: {
                    Text("History")
                } footer: {
                    Text("While incognito mode is on, reading progress is not saved. To do this for one title only, turn on Read privately in the ⋯ menu on its page. For a whole site, touch and hold it in Explore.")
                }
                Section {
                    Toggle("Show my library in iPhone search", isOn: $phoneSearch)
                } header: {
                    Text("Search")
                } footer: {
                    Text("Swipe down on the Home Screen and type a title to open it. Adult titles never show there, and nothing does while the app lock is on.")
                }
            case .tracking: TrackingSection()
            case .sync:
                FolderSyncSection()
                BackupSection()
            case .about: about
            }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var about: some View {
        AppUpdatesSection()
        Section {
            NavigationLink {
                WhatsNewView()
            } label: {
                Label("What's new", systemImage: "sparkles")
            }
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
        Section("About") {
            LabeledContent("Version", value: Bundle.main.versionString)
            Button("Show the welcome tour again") { onboardingDone = false }
            Text("Kotatsu for iPhone is a port of the Kotatsu Android app, distributed under the GPLv3 license.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ReaderDefaultsSection: View {
    @EnvironmentObject private var readerSettings: ReaderSettingsStore

    var body: some View {
        Section {
            Picker("Default mode", selection: $readerSettings.defaultMode) {
                ForEach(ReaderMode.allCases) { Text($0.title).tag($0) }
            }
            if readerSettings.defaultMode.isPaged {
                Toggle("Open webtoons as a long strip", isOn: $readerSettings.stripForWebtoons)
            }
            Toggle("Panel by panel", isOn: $readerSettings.panelView)
        } footer: {
            Text("Panel by panel zooms in on one panel at a time, in the modes that turn pages from side to side.")
        }
        Section {
            ForEach(ReaderPart.allCases) { part in
                NavigationLink { ReaderPartPage(part: part) } label: { Label(part.title, systemImage: part.systemImage) }
            }
        } footer: {
            Text("You can also change these while you read: tap the middle of a page, then the sliders button. Auto-scroll and the sleep timer are only there.")
        }
    }
}

private struct SitesAndContentSections: View {
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @EnvironmentObject private var registry: SourceRegistry
    @AppStorage(MangaDexRepository.languageKey) private var mangaDexLanguage = "en"
    @AppStorage(MangaDexRepository.dataSaverKey) private var mangaDexDataSaver = false
    @AppStorage(PrivateDNS.key) private var privateDNS = PrivateDNS.off
    @AppStorage(SmallerPictures.key) private var smallerPictures = SmallerPictures.off

    private let languages: [(String, String)] = [
        ("en", "English"), ("es", "Spanish"), ("es-la", "Spanish (Latin America)"), ("pt-br", "Portuguese (Brazil)"),
        ("fr", "French"), ("de", "German"), ("it", "Italian"), ("ru", "Russian"), ("id", "Indonesian"),
        ("vi", "Vietnamese"), ("tr", "Turkish"), ("pl", "Polish"), ("ja", "Japanese"), ("ko", "Korean"),
        ("zh", "Chinese (Simplified)"), ("zh-hk", "Chinese (Traditional)")
    ]

    var body: some View {
        Section {
            NavigationLink {
                SourcesSettingsView()
            } label: {
                LabeledContent("Sites", value: "\(registry.enabledIDs.count) on of \(registry.repositories.count)")
            }
        } footer: {
            Text("Turn on the sites you read. Search, suggestions and new titles only come from those.")
        }
        Section {
            Picker("Show", selection: $contentSettings.mode) {
                ForEach(ContentFilterMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text("Titles to show")
        } footer: {
            Text(contentSettings.mode.detail)
        }
        Section {
            NavigationLink("Hidden titles") { HiddenTitlesView() }
        }
        Section("MangaDex") {
            Picker("Chapter language", selection: $mangaDexLanguage) {
                ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
            }
            Toggle("Data saver (smaller images)", isOn: $mangaDexDataSaver)
        }
        Section {
            Picker("Smaller pictures", selection: $smallerPictures) {
                ForEach(SmallerPictures.allCases) { Text($0.title).tag($0) }
            }
        } header: {
            Text("Save mobile data")
        } footer: {
            Text("Covers and pages come through wsrv.nl, a free service that makes them smaller. Fine lines can look a little softer. The service sees your internet address and which pictures you load, also in incognito, and says it deletes its logs after 7 days. Pictures it can't get come straight from the site. MangaDex uses its own data saver instead. Downloads keep their full quality, and home servers are never sent there.")
        }
        Section {
            Picker("Private DNS", selection: $privateDNS) {
                ForEach(PrivateDNS.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: privateDNS) { _, value in value.apply() }
        } header: {
            Text("Connection")
        } footer: {
            Text("Try this when sites don't open on your internet connection but do on another one. The app then asks this provider where to find a site, instead of your internet provider. Robot checks in the app's browser don't use it, and a home server may need its number instead of its name.")
        }
    }
}

private struct StorageSection: View {
    @EnvironmentObject private var downloads: DownloadManager
    @State private var cacheSize = 0
    @State private var asksAboutCookies = false

    var body: some View {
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
            Button("Clear cookies") { asksAboutCookies = true }
                .confirmationDialog("Clear cookies?", isPresented: $asksAboutCookies, titleVisibility: .visible) {
                    Button("Clear cookies", role: .destructive) { Task { await BrowserVerifyView.forgetSites() } }
                } message: {
                    Text("This can help when a site keeps asking for a robot check. You'll be signed out of sites and may have to do their checks again. Your library stays.")
                }
        }
        .task { cacheSize = await ImageLoader.shared.diskUsage() }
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
    @ObservedObject private var leftOut = LeftOutTitles.shared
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
            if !leftOut.titles.isEmpty {
                NavigationLink { LeftOutTitlesView() } label: { LabeledContent("Titles left out of your backup", value: "\(leftOut.titles.count)") }
            }
            NavigationLink("Automatic backups") { AutoBackupsView() }
            NavigationLink("Add titles from a list") { LeftOutTitlesView(isPasted: true) }
            LibraryListButton()
            if manager.isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(manager.status ?? "Restoring…").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Backup and restore")
        } footer: {
            Text("Backups use the Android app's format, so you can restore a backup from Kotatsu on Android here, and restore an iPhone backup on Android. You can also restore a Tachiyomi or Mihon backup (.tachibk): titles from sites this app has come across with their categories, read chapters, bookmarks, notes and tracking, and the others go on a list so you can look for them on your sites. Restoring adds to what you already have.")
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
    @AppStorage(LibraryStore.onlyExpectedKey) private var onlyExpected = false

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
            if alerts.isEnabled { Toggle("Check titles when a chapter is expected", isOn: $onlyExpected) }
        } header: {
            Text("Notifications")
        } footer: {
            if alerts.permissionDenied {
                Text("Notifications are off for Kotatsu. Turn them on in the iPhone Settings app under Notifications.")
            } else {
                Text("Checks the titles in your library for new chapters in the background and notifies you. iOS decides the exact time, and checks also run when you open the app. Checking when a chapter is expected saves battery and data: titles with a regular schedule are left out until their day, but are still checked every three days.")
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
