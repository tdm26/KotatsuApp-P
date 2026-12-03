import SwiftUI

/// Android's Favourites screen: categories as tabs and a cover grid, with new-chapter badges.
struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var registry: SourceRegistry
    @EnvironmentObject private var progressStore: ReadingProgressStore
    @State private var selectedCategory: UUID?
    @State private var showManageCategories = false
    @State private var filter = ""

    private var items: [FavouriteEntry] {
        let list = library.entries(in: selectedCategory)
        guard !filter.isEmpty else { return list }
        return list.filter { $0.manga.title.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.entries.isEmpty {
                    ContentUnavailableView {
                        Label("Your library is empty", systemImage: "heart")
                    } description: {
                        Text("Tap the heart on any manga to add it here. Pull down to check for new chapters.")
                    }
                } else {
                    ScrollView {
                        categoryChips
                        if let error = library.lastUpdateError {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal)
                        }
                        LazyVGrid(columns: GridLayout.columns, spacing: 16) {
                            ForEach(items) { entry in
                                NavigationLink(value: entry.manga) {
                                    MangaGridCell(
                                        manga: entry.manga,
                                        badge: entry.newChapterCount,
                                        progress: progressStore.progress(for: entry.id)?.fraction
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        library.remove(mangaKey: entry.id)
                                    } label: {
                                        Label("Remove from library", systemImage: "heart.slash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                    .refreshable { await library.checkForUpdates(using: registry) }
                    .searchable(text: $filter, prompt: "Filter library")
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: Manga.self) { MangaDetailsView(manga: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await library.checkForUpdates(using: registry) }
                        } label: {
                            Label("Check for new chapters", systemImage: "arrow.clockwise")
                        }
                        .disabled(library.isCheckingUpdates)
                        Button {
                            showManageCategories = true
                        } label: {
                            Label("Manage categories", systemImage: "folder")
                        }
                    } label: {
                        if library.isCheckingUpdates {
                            ProgressView()
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .sheet(isPresented: $showManageCategories) {
                ManageCategoriesView()
            }
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", count: library.entries.count, id: nil)
                ForEach(library.categories) { category in
                    chip(title: category.title, count: library.entries(in: category.id).count, id: category.id)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func chip(title: String, count: Int, id: UUID?) -> some View {
        let selected = selectedCategory == id
        return Button {
            selectedCategory = id
        } label: {
            Text("\(title) \(count)")
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12)))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

struct ManageCategoriesView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var renaming: FavouriteCategory?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(library.categories) { category in
                        HStack {
                            Text(category.title)
                            Spacer()
                            Text("\(library.entries(in: category.id).count)")
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions {
                            if library.categories.count > 1 {
                                Button(role: .destructive) {
                                    library.deleteCategory(category.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            Button {
                                renameText = category.title
                                renaming = category
                            } label: {
                                Label("Rename", systemImage: "pencil")
                            }
                        }
                    }
                    .onMove { library.moveCategories(from: $0, to: $1) }
                } footer: {
                    Text("Swipe left to rename or delete. Deleting a category keeps its manga in your library.")
                }
                Section {
                    HStack {
                        TextField("New category", text: $newTitle)
                        Button("Add") {
                            library.createCategory(title: newTitle)
                            newTitle = ""
                        }
                        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle("Categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Rename category", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let renaming { library.renameCategory(renaming.id, to: renameText) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }
}
