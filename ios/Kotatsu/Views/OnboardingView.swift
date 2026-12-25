import SwiftUI

enum Onboarding {
    static let doneKey = "kotatsu.onboarding.done.v1"

    /// People updating from an older build already know the app, so they skip the tour.
    @MainActor
    static func skipForExistingUsers(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: doneKey) == nil else { return }
        let used = defaults.object(forKey: "kotatsu.sources.enabled.v1") != nil
            || defaults.object(forKey: "kotatsu.reading-progress.v1") != nil
            || !LibraryStore.shared.entries.isEmpty
        if used { defaults.set(true, forKey: doneKey) }
    }
}

/// The first-launch walkthrough: what the app does, sites, reading style, sync and looks.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0
    private let lastPage = 4

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                WelcomePage().tag(0)
                PickSitesPage().tag(1)
                ReadingStylePage().tag(2)
                SyncPage().tag(3)
                LooksPage().tag(4)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            HStack {
                if page < lastPage {
                    Button("Skip") { onFinish() }
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    if page < lastPage {
                        withAnimation { page += 1 }
                    } else {
                        onFinish()
                    }
                } label: {
                    Text(page < lastPage ? "Next" : "Start reading")
                        .bold()
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .interactiveDismissDisabled()
    }
}

private struct OnboardingPage<Content: View>: View {
    let systemImage: String
    let title: String
    let text: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 52))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 40)
                Text(title)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text(text)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                content
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct WelcomePage: View {
    var body: some View {
        OnboardingPage(systemImage: "books.vertical.fill", title: "Welcome to Kotatsu",
                       text: "Read manga, manhwa and webtoons from hundreds of sites in one app. Here's a quick setup; you can change all of it later in Settings.") {
            VStack(alignment: .leading, spacing: 12) {
                Label("Save titles to your library and get new chapter alerts", systemImage: "heart.text.square")
                Label("Download chapters to read offline", systemImage: "arrow.down.circle")
                Label("Search every site at once", systemImage: "magnifyingglass")
            }
            .padding(.top, 8)
        }
    }
}

private struct PickSitesPage: View {
    @EnvironmentObject private var registry: SourceRegistry

    private var featured: [MangaRepository] {
        let list = registry.repositories.filter { repository in
            repository.source.family == "Custom" && repository.source.language == "en"
                && !repository.source.isAdultOnly && repository.source.id != LocalRepository.source.id
        }
        return Array(registry.workingFirst(list).prefix(10))
    }

    var body: some View {
        OnboardingPage(systemImage: "globe", title: "Pick your sites",
                       text: "Turn on a few popular sites to start. Hundreds more are in Explore › Find and add sites.") {
            VStack(spacing: 0) {
                ForEach(featured, id: \.source.id) { repository in
                    Toggle(repository.source.name, isOn: Binding(
                        get: { registry.isEnabled(repository.source.id) },
                        set: { registry.setEnabled($0, sourceID: repository.source.id) }
                    ))
                    .padding(.vertical, 8)
                    Divider()
                }
            }
        }
    }
}

private struct ReadingStylePage: View {
    @EnvironmentObject private var readerSettings: ReaderSettingsStore

    var body: some View {
        OnboardingPage(systemImage: "book.pages", title: "How do you read?",
                       text: "Pick the default reading style. You can change it for each title from the reader.") {
            VStack(spacing: 10) {
                ForEach(ReaderMode.allCases) { mode in
                    Button {
                        readerSettings.defaultMode = mode
                    } label: {
                        HStack {
                            Label(mode.title, systemImage: mode.systemImage)
                            Spacer()
                            if readerSettings.defaultMode == mode {
                                Image(systemName: "checkmark.circle.fill")
                            }
                        }
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SyncPage: View {
    @ObservedObject private var sync = FolderSync.shared
    @State private var showPicker = false

    var body: some View {
        OnboardingPage(systemImage: "icloud", title: "Use it on all your devices",
                       text: "Pick a folder in iCloud Drive and pick the same folder on your other iPhone, iPad or Mac. Your library, progress and settings follow you.") {
            if let name = sync.folderName {
                Label("Syncing with \(name)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Choose a sync folder") { showPicker = true }
                    .buttonStyle(.bordered)
                Text("Optional. You can do this later in Settings › Sync between devices.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { sync.setFolder(url) }
        }
    }
}

private struct LooksPage: View {
    @AppStorage(ThemeMode.key) private var mode = ThemeMode.system
    @AppStorage(AccentTheme.key) private var accent = AccentTheme.kotatsu

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: 12)]

    var body: some View {
        OnboardingPage(systemImage: "paintpalette", title: "Make it yours",
                       text: "Choose light or dark and a colour. More options, including app icons, are in Settings › Appearance.") {
            Picker("Theme", selection: $mode) {
                ForEach(ThemeMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(AccentTheme.allCases) { theme in
                    Button {
                        accent = theme
                    } label: {
                        Circle()
                            .fill(theme.color)
                            .frame(width: 40, height: 40)
                            .overlay(Circle().stroke(Color.primary, lineWidth: accent == theme ? 3 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(theme.title)
                }
            }
            .padding(.top, 8)
        }
    }
}
