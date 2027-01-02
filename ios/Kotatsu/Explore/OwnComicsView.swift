import SwiftUI

/// The reader's own comics: files on this device, and servers at home.
struct OwnComicsView: View {
    @EnvironmentObject private var registry: SourceRegistry
    @State private var showImporter = false
    @State private var importsFolder = false
    @State private var isImporting = false
    @State private var importMessage: String?

    var body: some View {
        List {
            Section {
                NavigationLink(value: Screen.source(LocalRepository.source.id)) {
                    Label("On this iPhone", systemImage: "iphone")
                }
                Button {
                    importsFolder = false
                    showImporter = true
                } label: {
                    Label("Open a CBZ, CBR, EPUB or PDF file", systemImage: "doc.badge.plus")
                }
                Button {
                    importsFolder = true
                    showImporter = true
                } label: {
                    HStack {
                        Label(isImporting ? "Copying…" : "Add a folder of comics", systemImage: "folder.badge.plus")
                        if isImporting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isImporting)
            } header: {
                Text("Files")
            } footer: {
                Text("You can also put comics in the Kotatsu › Local folder in the Files app. A folder becomes one title, with a chapter for each file or folder in it.")
            }
            Section("Servers at home") {
                ForEach(registry.repositories.map(\.source).filter { HomeServer.isServer($0.id) }) { source in
                    NavigationLink(value: Screen.source(source.id)) { SourceLabel(source: source) }
                }
                NavigationLink(value: Screen.homeServers) {
                    Label("Connect Komga, Kavita or another server", systemImage: "server.rack")
                }
            }
        }
        .navigationTitle("Your own comics")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importsFolder ? [.folder] : LocalRepository.importTypes, allowsMultipleSelection: true) { result in
            isImporting = true
            Task {
                importMessage = await Task.detached(priority: .userInitiated) { LocalImport.handle(result) }.value
                isImporting = false
                NotificationCenter.default.post(name: LocalRepository.didChange, object: nil)
            }
        }
        .alert("Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }
}

/// Sites kept at the top of Explore, in the order they were pinned.
struct PinnedSites: RawRepresentable, Equatable {
    static let key = "kotatsu.explore.pinned.v1"

    private(set) var ids: [String]

    init(rawValue: String) { ids = rawValue.split(separator: "\n").map(String.init) }
    var rawValue: String { ids.joined(separator: "\n") }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    mutating func toggle(_ id: String) {
        if contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
    }

    /// The pinned ones first; the others keep their order.
    func sorted<T>(_ items: [T], id: (T) -> String) -> [T] {
        ids.compactMap { pinned in items.first { id($0) == pinned } } + items.filter { !contains(id($0)) }
    }
}
