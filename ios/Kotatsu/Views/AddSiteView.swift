import SwiftUI

/// "Add a site": paste a web address, the app checks which engine the site runs on and adds it
/// when a built-in engine can read it. Otherwise it offers a prefilled GitHub site request.
struct AddSiteView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var address = ""
    @State private var isChecking = false
    @State private var outcome: SiteDetector.Outcome?
    @State private var invalidAddress = false
    @State private var added = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("mangasite.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { Task { await check() } }
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text(isChecking ? "Checking the site…" : "Check site")
                            if isChecking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isChecking || address.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Web address")
                } footer: {
                    Text(invalidAddress
                         ? "That doesn't look like a web address. Try something like mangasite.com."
                         : "Paste the site's address. The app checks whether it runs on an engine it already supports (Madara, MangaReader, MadTheme, Keyoapp or ZeistManga).")
                }

                if let outcome { result(outcome) }

                let mine = registry.repositories.filter { UserSites.isUserSite($0.source.id) }
                if !mine.isEmpty {
                    Section("Sites you added") {
                        ForEach(mine, id: \.source.id) { repository in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(repository.source.name)
                                Text([repository.source.domain, repository.source.family].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { registry.removeUserSite(repository.source.id) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Add a site")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    @ViewBuilder
    private func result(_ outcome: SiteDetector.Outcome) -> some View {
        switch outcome {
        case let .alreadyInApp(sourceID, name):
            Section("Already in the app") {
                Label("\(name) is already one of the app's sites.", systemImage: "checkmark.circle")
                if registry.isEnabled(sourceID) {
                    Text("It's turned on. Find it in Explore.").foregroundStyle(.secondary)
                } else {
                    Button("Turn it on") { registry.setEnabled(true, sourceID: sourceID) }
                }
            }
        case let .supported(site, sample):
            Section {
                Label("\(site.name) works with the \(site.engine.label) engine.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("Found \(sample.count) manga on its first page, for example: \(sample.prefix(3).map(\.title).joined(separator: ", ")).")
                    .font(.callout)
                if added || registry.isEnabled(site.id) && registry.repository(for: site.id) != nil {
                    Label("Added and turned on. Find it in Explore.", systemImage: "plus.circle.fill")
                } else {
                    Button("Add \(site.name)") {
                        registry.addUserSite(site)
                        added = true
                    }
                    .bold()
                }
            } header: {
                Text("Supported")
            } footer: {
                Text("Language: \(Locale.current.localizedString(forLanguageCode: site.language) ?? site.language). If chapters or pages don't load, remove it and send a site request instead.")
            }
        case let .needsCustomCode(request):
            Section {
                Label("\(request.name) needs its own code.", systemImage: "wrench.and.screwdriver")
                Text(request.reason).font(.callout).foregroundStyle(.secondary)
                if let url = request.issueURL {
                    Button("Request this site on GitHub") { openURL(url) }
                        .bold()
                }
            } header: {
                Text("Not supported yet")
            } footer: {
                Text("This opens a prefilled site request on the app's GitHub page. Sign in to GitHub and tap Submit, and the site can be added in a future build.")
            }
        }
    }

    private func check() async {
        invalidAddress = SiteDetector.normalizedURL(address) == nil
        guard !invalidAddress else { outcome = nil; return }
        isChecking = true
        added = false
        outcome = await SiteDetector().detect(address, existing: registry.repositories.map(\.source))
        isChecking = false
    }
}
