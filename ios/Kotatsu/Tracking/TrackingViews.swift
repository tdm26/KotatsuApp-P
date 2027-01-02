import AuthenticationServices
import SwiftUI

/// Settings > Tracking: sign in to AniList, MyAnimeList, Kitsu and MangaUpdates.
struct TrackingSection: View {
    @AppStorage(Tracker.sendsStarsKey) private var sendsStars = false
    @AppStorage(Tracker.offersKey) private var offers = false

    var body: some View {
        Section {
            ForEach(Tracker.all) { tracker in
                TrackerAccountRow(tracker: tracker)
            }
        } header: {
            Text("Tracking")
        } footer: {
            Text("Link titles from a title's ••• menu › Tracking, or many at once with Link library titles. Finished chapters then update your progress on every linked service, like on Android.")
        }
        Section {
            Toggle("Offer tracking for new titles", isOn: $offers)
            Toggle("Send my stars as scores", isOn: $sendsStars)
        } footer: {
            Text("The first opens a title's Tracking page when you add it to your library. The second sets your score on AniList, MyAnimeList and Kitsu when you rate a linked title: five stars are 10 out of 10.")
        }
    }
}

private struct TrackerAccountRow: View {
    @ObservedObject var tracker: Tracker
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var isSigningIn = false
    @State private var showPasswordSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if tracker.isSignedIn {
                LabeledContent(tracker.name, value: tracker.userName ?? "Signed in")
                HStack {
                    Text("\(tracker.links.count) linked").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Sign out", role: .destructive) { tracker.signOut() }
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
                NavigationLink("Link library titles") { LinkLibraryView(tracker: tracker) }
                    .font(.subheadline)
                if tracker.backend.canList {
                    NavigationLink("Add titles from my list") { ImportListView(tracker: tracker) }
                        .font(.subheadline)
                }
            } else {
                Button {
                    switch tracker.backend.signIn {
                    case .web: Task { await webSignIn() }
                    case .password: showPasswordSheet = true
                    }
                } label: {
                    HStack {
                        Text("Sign in to \(tracker.name)")
                        if isSigningIn { Spacer(); ProgressView() }
                    }
                }
                .disabled(isSigningIn)
            }
            if let error = tracker.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .sheet(isPresented: $showPasswordSheet) {
            PasswordSignInSheet(tracker: tracker)
        }
    }

    private func webSignIn() async {
        guard case let .web(scheme) = tracker.backend.signIn, let url = tracker.beginWebSignIn() else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let callback = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: scheme, preferredBrowserSession: .shared)
            await tracker.finishWebSignIn(callback: callback)
        } catch {
            // The user closed the sign-in page.
        }
    }
}

/// Kitsu and MangaUpdates only offer sign-in with the account's name and password.
private struct PasswordSignInSheet: View {
    @ObservedObject var tracker: Tracker
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var password = ""
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email or user name", text: $user)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                } footer: {
                    Text("Your password goes only to \(tracker.name). The app keeps the sign-in token in the iPhone Keychain, not your password.")
                }
                if let error = tracker.lastError {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Sign in to \(tracker.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sign in") {
                        isWorking = true
                        Task {
                            await tracker.passwordSignIn(user: user, password: password)
                            isWorking = false
                            if tracker.isSignedIn { dismiss() }
                        }
                    }
                    .disabled(user.isEmpty || password.isEmpty || isWorking)
                }
            }
        }
    }
}

/// The Tracking sheet on a title's page: every service, linked or not.
struct TrackingHubSheet: View {
    let manga: Manga
    let chapters: [Chapter]
    let readChapters: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Tracker.all) { tracker in
                    TrackerHubRow(tracker: tracker, manga: manga, chapters: chapters, readChapters: readChapters)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct TrackerHubRow: View {
    @ObservedObject var tracker: Tracker
    let manga: Manga
    let chapters: [Chapter]
    let readChapters: Int

    var body: some View {
        NavigationLink {
            TrackingSheet(tracker: tracker, manga: manga, chapters: chapters, readChapters: readChapters)
        } label: {
            LabeledContent(tracker.name, value: status)
        }
    }

    private var status: String {
        guard tracker.isSignedIn else { return "Not signed in" }
        guard let link = tracker.links[manga.key] else { return "Not linked" }
        return "\(link.status.title) · \(link.progress)"
    }
}

/// One service: link the title, then change status and progress.
struct TrackingSheet: View {
    @ObservedObject var tracker: Tracker
    let manga: Manga
    let chapters: [Chapter]
    /// The highest chapter read here.
    let readChapters: Int
    @State private var query = ""
    @State private var results: [TrackMedia] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var isSaving = false
    @State private var linksPrivately = false

    var body: some View {
        Group {
            if !tracker.isSignedIn {
                ContentUnavailableView("Not signed in", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("Sign in to \(tracker.name) in Settings › Tracking first."))
            } else if let link = tracker.links[manga.key] {
                linkedForm(link)
            } else {
                searchList
            }
        }
        .navigationTitle(tracker.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isSaving { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)) } }
    }

    private func linkedForm(_ link: TrackLink) -> some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    CoverImage(url: link.coverURL).frame(width: 50, height: 70)
                    VStack(alignment: .leading) {
                        Text(link.title).font(.headline)
                        if let url = link.siteURL { Link("Open on \(tracker.name)", destination: url).font(.footnote) }
                    }
                }
            }
            Section {
                Picker("Status", selection: Binding(get: { link.status }, set: { value in save(status: value) })) {
                    ForEach(TrackStatus.allCases) { Text($0.title).tag($0) }
                }
                Stepper(value: Binding(get: { link.progress }, set: { value in save(progress: value) }), in: 0...max(link.totalChapters ?? 9999, link.progress)) {
                    LabeledContent("Chapters read", value: link.totalChapters.map { "\(link.progress) / \($0)" } ?? "\(link.progress)")
                }
                if !tracker.backend.scores.isEmpty {
                    let score = link.score ?? 0
                    Picker("Score", selection: Binding(get: { score }, set: { save(score: $0) })) {
                        Text(Tracker.scoreText(0)).tag(0.0)
                        ForEach(tracker.backend.scores.reversed(), id: \.self) { Text(Tracker.scoreText($0)).tag($0) }
                        // Set on the website, in smaller steps.
                        if score != 0, !tracker.backend.scores.contains(score) { Text(Tracker.scoreText(score)).tag(score) }
                    }
                }
                if tracker.backend.canHide {
                    Toggle("Only I can see this", isOn: Binding(get: { link.isPrivate == true }, set: { save(isPrivate: $0) }))
                }
            } footer: {
                if let error = tracker.lastError {
                    Text(error)
                } else if tracker.backend.canHide {
                    Text("Only I can see this: hides the title from other people on \(tracker.name).")
                }
            }
            if link.progress > readChapters, !chapters.isEmpty {
                Section {
                    Button("Mark chapters up to \(link.progress) as read here") {
                        ReadingProgressStore.shared.markRead(upTo: link.progress, of: manga, chapters: chapters)
                    }
                } footer: {
                    Text("You're further on \(tracker.name) than in this app.")
                }
            }
            Section {
                Button("Stop tracking", role: .destructive) { tracker.unlink(mangaKey: manga.key) }
            }
        }
        .task { await tracker.refresh(mangaKey: manga.key) }
    }

    private var searchList: some View {
        List {
            if isSearching { HStack { Spacer(); ProgressView(); Spacer() } }
            if let searchError { Text(searchError).foregroundStyle(.secondary) }
            if let error = tracker.lastError { Text(error).foregroundStyle(.red) }
            if tracker.backend.canHide, !results.isEmpty {
                Toggle("Only I can see it on \(tracker.name)", isOn: $linksPrivately)
            }
            ForEach(results) { media in
                Button {
                    isSaving = true
                    Task {
                        await tracker.link(mangaKey: manga.key, media: media, readChapters: readChapters,
                                           privately: tracker.backend.canHide && linksPrivately)
                        isSaving = false
                    }
                } label: {
                    HStack(spacing: 12) {
                        CoverImage(url: media.coverURL).frame(width: 44, height: 62)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(media.title).foregroundStyle(.primary)
                            if let native = media.nativeTitle { Text(native).font(.caption).foregroundStyle(.secondary) }
                            if let chapters = media.chapters { Text("\(chapters) chapters").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(tracker.name), or paste a link")
        .onSubmit(of: .search) { Task { await search() } }
        .task {
            if query.isEmpty { query = manga.title; await search() }
        }
    }

    private func search() async {
        isSearching = true
        searchError = nil
        defer { isSearching = false }
        do {
            results = try await tracker.search(query)
            if results.isEmpty { searchError = "No matches. Try another title, or paste the link of its page on \(tracker.name)." }
        } catch {
            searchError = error.userMessage
        }
    }

    private func save(isPrivate: Bool) {
        isSaving = true
        Task {
            await tracker.setPrivate(isPrivate, mangaKey: manga.key)
            isSaving = false
        }
    }

    private func save(score: Double) {
        isSaving = true
        Task {
            await tracker.setScore(score, mangaKey: manga.key)
            isSaving = false
        }
    }

    private func save(status: TrackStatus? = nil, progress: Int? = nil) {
        isSaving = true
        Task {
            await tracker.update(mangaKey: manga.key, status: status, progress: progress)
            isSaving = false
        }
    }
}
