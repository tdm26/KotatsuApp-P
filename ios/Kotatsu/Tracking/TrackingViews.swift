import AuthenticationServices
import SwiftUI

/// Settings > Tracking.
struct TrackingSection: View {
    @EnvironmentObject private var tracker: AniListTracker
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var isSigningIn = false

    var body: some View {
        Section {
            if tracker.isSignedIn {
                LabeledContent("AniList", value: tracker.userName ?? "Signed in")
                LabeledContent("Linked titles", value: "\(tracker.links.count)")
                Button("Sign out of AniList", role: .destructive) { tracker.signOut() }
            } else {
                Button {
                    Task { await signIn() }
                } label: {
                    HStack {
                        Text("Sign in to AniList")
                        if isSigningIn { Spacer(); ProgressView() }
                    }
                }
                .disabled(isSigningIn)
            }
        } header: {
            Text("Tracking")
        } footer: {
            if let error = tracker.lastError {
                Text(error)
            } else {
                Text("Link titles to AniList from a title's page. Finished chapters then update your AniList progress, like on Android.")
            }
        }
    }

    private func signIn() async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: AniListTracker.authorizeURL,
                callbackURLScheme: "kotatsu",
                preferredBrowserSession: .shared
            )
            await tracker.finishSignIn(callback: callback)
        } catch {
            // The user closed the sign-in page.
        }
    }
}

/// The tracking sheet on a title's page: link to AniList, then change status and progress.
struct TrackingSheet: View {
    let manga: Manga
    let readChapters: Int
    @EnvironmentObject private var tracker: AniListTracker
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [AniListMedia] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Group {
                if !tracker.isSignedIn {
                    ContentUnavailableView("Not signed in", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("Sign in to AniList in Settings › Tracking first."))
                } else if let link = tracker.links[manga.key] {
                    linkedForm(link)
                } else {
                    searchList
                }
            }
            .navigationTitle("AniList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .overlay { if isSaving { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10)) } }
        }
    }

    private func linkedForm(_ link: TrackLink) -> some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    CoverImage(url: link.coverURL).frame(width: 50, height: 70)
                    VStack(alignment: .leading) {
                        Text(link.title).font(.headline)
                        if let url = link.siteURL { Link("Open on AniList", destination: url).font(.footnote) }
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
            } footer: {
                if let error = tracker.lastError { Text(error) }
            }
            Section {
                Button("Stop tracking", role: .destructive) { tracker.unlink(mangaKey: manga.key) }
            }
        }
    }

    private var searchList: some View {
        List {
            if isSearching { HStack { Spacer(); ProgressView(); Spacer() } }
            if let searchError { Text(searchError).foregroundStyle(.secondary) }
            ForEach(results) { media in
                Button {
                    isSaving = true
                    Task {
                        await tracker.link(mangaKey: manga.key, media: media, readChapters: readChapters)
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
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search AniList")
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
            if results.isEmpty { searchError = "No matches. Try another title." }
        } catch {
            searchError = error.userMessage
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
