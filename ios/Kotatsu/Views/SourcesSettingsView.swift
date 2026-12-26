import SwiftUI

/// Android's "Manage sources": search every site, filter them and switch them on or off.
struct SourcesSettingsView: View {
    enum Visibility: String, CaseIterable, Identifiable {
        case all, on, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "All sites"
            case .on: return "Turned on"
            case .off: return "Turned off"
            }
        }
    }

    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @AppStorage("kotatsu.sources.language-filter.v1") private var language = "en"
    @AppStorage("kotatsu.sources.family-filter.v1") private var family = "all"
    @AppStorage("kotatsu.sources.hide-adult.v1") private var hideAdult = false
    @State private var visibility: Visibility = .all
    @State private var search = ""
    @State private var showAddSite = false

    private var languages: [String] {
        Array(Set(registry.repositories.map(\.source.language))).sorted { languageName($0) < languageName($1) }
    }

    private var families: [String] {
        Array(Set(registry.repositories.map(\.source.family))).sorted()
    }

    private var filtered: [MangaRepository] {
        let needle = search.trimmingCharacters(in: .whitespaces)
        return registry.repositories.filter { repository in
            let source = repository.source
            if (contentSettings.mode == .safe || hideAdult) && source.isAdultOnly { return false }
            switch visibility {
            case .all: break
            case .on: if !registry.isEnabled(source.id) { return false }
            case .off: if registry.isEnabled(source.id) { return false }
            }
            if family != "all" && source.family != family { return false }
            if !needle.isEmpty {
                // Searching ignores the language filter so any site can be found by name or web address.
                return source.name.localizedCaseInsensitiveContains(needle)
                    || (source.domain ?? "").localizedCaseInsensitiveContains(needle)
                    || languageName(source.language).localizedCaseInsensitiveContains(needle)
            }
            return language == "all" || source.language == language || source.language == "multi"
        }
    }

    private var activeFilterCount: Int {
        (visibility == .all ? 0 : 1) + (family == "all" ? 0 : 1) + (hideAdult ? 1 : 0) + (language == "all" ? 0 : 1)
    }

    var body: some View {
        let shown = filtered
        let enabled = shown.filter { registry.isEnabled($0.source.id) }
        let off = shown.filter { !registry.isEnabled($0.source.id) && !$0.source.isDown }
        let working = off.filter { registry.workingIDs.contains($0.source.id) }
        let unsure = off.filter { !registry.workingIDs.contains($0.source.id) }
        let down = shown.filter { !registry.isEnabled($0.source.id) && $0.source.isDown }
        List {
            Section {
                Button {
                    showAddSite = true
                } label: {
                    Label("Add a site by its web address", systemImage: "plus.circle")
                }
            } footer: {
                Text("Sites on a supported engine are added right away. Others can be requested on GitHub.")
            }
            Section {
                NavigationLink {
                    SourceHealthView()
                } label: {
                    Label("Check which sites are working", systemImage: "stethoscope")
                }
            }
            SiteListSection()
            Section {
                Picker("Language", selection: $language) {
                    Text("All languages").tag("all")
                    ForEach(languages, id: \.self) { code in
                        Text(languageName(code)).tag(code)
                    }
                }
                Picker("Show", selection: $visibility) {
                    ForEach(Visibility.allCases) { Text($0.title).tag($0) }
                }
                Picker("Site type", selection: $family) {
                    Text("All types").tag("all")
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                if contentSettings.mode != .safe {
                    Toggle("Hide 18+ sites", isOn: $hideAdult)
                }
            } header: {
                Text("Filters")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Showing \(shown.count) of \(registry.repositories.count) sites. \(registry.enabledIDs.count) are turned on.")
                    if contentSettings.mode == .safe {
                        Text("Adult-only sites are hidden while the Kids friendly content setting is on.")
                    }
                }
            }

            if shown.isEmpty {
                Section {
                    Text("No sites match. Try another name, or change the filters.")
                        .foregroundStyle(.secondary)
                    if activeFilterCount > 0 {
                        Button("Reset filters", action: resetFilters)
                    }
                }
            }
            if !enabled.isEmpty {
                Section("On (\(enabled.count))") {
                    ForEach(enabled, id: \.source.id) { row($0) }
                }
            }
            if !working.isEmpty {
                Section {
                    ForEach(working, id: \.source.id) { row($0) }
                } header: {
                    Text("Working (\(working.count))")
                } footer: {
                    Text("A chapter opened on these sites when all sites were last checked.")
                }
            }
            if !unsure.isEmpty {
                Section {
                    ForEach(unsure, id: \.source.id) { row($0) }
                } header: {
                    Text(working.isEmpty ? "Available (\(unsure.count))" : "May work (\(unsure.count))")
                } footer: {
                    Text("The last check couldn't open a chapter here. Many of these sites ask for a quick \"are you human\" check first, which you can do in the app.")
                }
            }
            if !down.isEmpty {
                Section {
                    DisclosureGroup("Not working lately (\(down.count))") {
                        ForEach(down, id: \.source.id) { row($0) }
                    }
                } footer: {
                    Text("These sites had closed or changed when all sites were last checked. They're left out of searches, but you can still turn them on.")
                }
            }
        }
        .searchable(text: $search, prompt: "Search \(registry.repositories.count) sites by name or address")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAddSite) { AddSiteView() }
        .toolbar {
            if activeFilterCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Reset", action: resetFilters)
                }
            }
        }
    }

    private func resetFilters() {
        language = "all"
        family = "all"
        visibility = .all
        hideAdult = false
    }

    private func row(_ repository: MangaRepository) -> some View {
        Toggle(isOn: Binding(
            get: { registry.isEnabled(repository.source.id) },
            set: { registry.setEnabled($0, sourceID: repository.source.id) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(repository.source.name)
                    if repository.source.isDown {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Not working lately")
                    }
                    if registry.workingIDs.contains(repository.source.id) {
                        Image(systemName: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .accessibilityLabel("Worked in the last check")
                    }
                    if repository.source.isAdultOnly {
                        Text("18+")
                            .font(.caption2.bold())
                            .padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.red.opacity(0.2)))
                    }
                }
                Text([languageName(repository.source.language), repository.source.domain, repository.source.family]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func languageName(_ code: String) -> String {
        if code == "multi" { return "Multilingual" }
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
