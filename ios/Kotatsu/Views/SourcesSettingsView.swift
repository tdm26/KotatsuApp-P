import SwiftUI

/// Android's "Manage sources": search all sites, filter by language and switch them on or off.
struct SourcesSettingsView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var contentSettings: ContentSettingsStore
    @AppStorage("kotatsu.sources.language-filter.v1") private var language = "en"
    @State private var search = ""

    private var languages: [String] {
        Array(Set(registry.repositories.map(\.source.language))).sorted { languageName($0) < languageName($1) }
    }

    private var filtered: [MangaRepository] {
        registry.repositories.filter { repository in
            let source = repository.source
            if contentSettings.mode == .safe && source.isAdultOnly { return false }
            if !search.isEmpty {
                return source.name.localizedCaseInsensitiveContains(search)
            }
            return language == "all" || source.language == language || source.language == "multi"
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Language", selection: $language) {
                    Text("All languages").tag("all")
                    ForEach(languages, id: \.self) { code in
                        Text(languageName(code)).tag(code)
                    }
                }
            } footer: {
                if contentSettings.mode == .safe {
                    Text("Adult-only sites are hidden while the Kids friendly content setting is on.")
                }
            }

            let enabled = filtered.filter { registry.isEnabled($0.source.id) }
            if !enabled.isEmpty {
                Section("On") {
                    ForEach(enabled, id: \.source.id) { row($0) }
                }
            }
            Section("Available") {
                ForEach(filtered.filter { !registry.isEnabled($0.source.id) }, id: \.source.id) { row($0) }
            }
        }
        .searchable(text: $search, prompt: "Search \(registry.repositories.count) sources")
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ repository: MangaRepository) -> some View {
        Toggle(isOn: Binding(
            get: { registry.isEnabled(repository.source.id) },
            set: { registry.setEnabled($0, sourceID: repository.source.id) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(repository.source.name)
                    if repository.source.isAdultOnly {
                        Text("18+")
                            .font(.caption2.bold())
                            .padding(.horizontal, 4)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.red.opacity(0.2)))
                    }
                }
                Text("\(languageName(repository.source.language)) · \(repository.source.coverage)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func languageName(_ code: String) -> String {
        if code == "multi" { return "Multilingual" }
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }
}
